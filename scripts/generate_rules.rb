#!/usr/bin/env ruby

# Uses an LLM to turn each cluster into a YAML rule, with weighting.
require "json"
require "yaml"
require "fileutils"
require "set"
require "open3"
require "shellwords"

CLUSTERS_FILE = "tmp/rule_clusters.json"
SCORES_FILE   = "tmp/reviewer_scores.json"
RULES_DIR     = ".ai/rules"
PRS_DIR       = "prs"
LAST_PROCESSED_PR_FILE = "tmp/last_processed_rule_pr.json"
LLM_COMMAND = ENV.fetch("LLM_COMMAND", "ollama run qwen2.5-coder:7b-instruct-q4_K_M")

FileUtils.mkdir_p(RULES_DIR)

def llm(prompt)
  cmd = Shellwords.split(LLM_COMMAND)
  raise "LLM_COMMAND is empty" if cmd.empty?

  out, err, status = Open3.capture3(*cmd, prompt)
  raise "LLM command failed: #{err.strip.empty? ? out.strip : err.strip}" unless status.success?

  out
rescue Errno::ENOENT
  raise "LLM command not found: #{cmd.first}. Install it or set LLM_COMMAND"
end

def sanitize_llm_output(text)
  text.to_s
    .gsub(/\e\[[\d;?]*[ -\/]*[@-~]/, "")
    .scrub
    .gsub(/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/, "")
end

def valid_rule?(rule)
  rule.is_a?(Hash) && %w[id description bad_example good_example].all? { |key| rule[key].to_s.strip != "" }
end

def extract_rule_field(text, field)
  patterns = [
    /"#{field}"\s*:\s*"((?:\\.|[^"\\])*)"/m,
    /^\s*#{field}:\s*[>|-]?\s*(.+?)(?=^\s*[a-z_]+:|\z)/m
  ]

  patterns.each do |pattern|
    match = text.match(pattern)
    next unless match

    value = match[1].to_s.strip
    next if value.empty?

    return value.gsub(/\"/, '"').gsub(/\n/, "\n").strip
  end

  nil
end

def parse_rule_candidate(candidate)
  parsed = JSON.parse(candidate)
  parsed = parsed.first if parsed.is_a?(Array)
  return parsed if valid_rule?(parsed)
rescue JSON::ParserError
  begin
    parsed = YAML.safe_load(candidate)
    parsed = parsed.first if parsed.is_a?(Array)
    return parsed if valid_rule?(parsed)
  rescue Psych::Exception
    nil
  end

  nil
end

def extract_rule_from_response(answer)
  cleaned = sanitize_llm_output(answer)
  candidates = [
    cleaned[/```json\s*(.*?)```/m, 1],
    cleaned[/\{.*\}/m],
    cleaned[/```(?:yaml)?\s*(.*?)```/m, 1],
    cleaned[/^-\s+id:.*$/m]
  ].compact

  candidates.each do |candidate|
    rule = parse_rule_candidate(candidate)
    return rule if valid_rule?(rule)
  end

  fallback_rule = {
    "id" => extract_rule_field(cleaned, "id"),
    "description" => extract_rule_field(cleaned, "description"),
    "bad_example" => extract_rule_field(cleaned, "bad_example"),
    "good_example" => extract_rule_field(cleaned, "good_example")
  }

  valid_rule?(fallback_rule) ? fallback_rule : nil
end

def infer_applies_to(rule_description, source_paths)
  # Simple heuristic: if 70% of source paths are under a directory, suggest that pattern
  return [] if source_paths.empty?
  dirs = source_paths.map { |p| p.split("/").first(2).join("/") }.compact
  return [] if dirs.empty?
  most_common = dirs.tally.max_by { |_, count| count }
  return [] unless most_common && most_common[1] > source_paths.size * 0.7
  ["#{most_common[0]}/**/*"]
end

def load_existing_rules
  rules = {}
  Dir.glob("#{RULES_DIR}/*.yml").each do |f|
    cat = File.basename(f, ".yml")
    data = YAML.load_file(f)
    next unless data && data["rules"]
    rules[cat] = data["rules"]
  end
  rules
end

def save_rules(rules_by_cat)
  rules_by_cat.each do |cat, entries|
    path = File.join(RULES_DIR, "#{cat}.yml")
    File.write(path, { "rules" => entries }.to_yaml)
  end
end

def load_prs
  Dir.glob(File.join(PRS_DIR, "*.json")).sort_by do |path|
    File.basename(path, ".json").to_i
  end.filter_map do |path|
    pr = JSON.parse(File.read(path))
    pr if pr.is_a?(Hash) && pr["number"]
  rescue JSON::ParserError => e
    warn "Skipping invalid PR JSON #{path}: #{e.message}"
    nil
  end
end

def main(incremental: true)
  # Load last processed PR number
  last_pr = incremental && File.exist?(LAST_PROCESSED_PR_FILE) ? JSON.parse(File.read(LAST_PROCESSED_PR_FILE))["last_pr"] : 0

  # Load PR data
  pr_data = load_prs
  new_prs = pr_data.select { |pr| pr["number"] > last_pr }

  if incremental && new_prs.empty?
    puts "No new PRs to process. Regenerating rules from existing clusters."
  end

  puts "Processing #{new_prs.size} new PRs (incremental mode)" if incremental && new_prs.any?

  # Extract clusters from only new PRs? For simplicity, re‑cluster all comments.
  # But we can run cluster_rules.rb on the full dataset anyway – it's cheap.
  # We'll assume clusters already exist in CLUSTERS_FILE.
  clusters = JSON.parse(File.read(CLUSTERS_FILE))
  scores = File.exist?(SCORES_FILE) ? JSON.parse(File.read(SCORES_FILE)) : {}

  # Load existing rules to merge
  existing_rules_by_cat = incremental ? load_existing_rules : {}

  new_rules_by_cat = {}
  clusters.each_with_index do |items, idx|
    next if items.size < 3
    # Check if this cluster's source PRs are all older than last_pr (optional)
    # For now we process all clusters but will merge with incremental flag
    sample = items.first(5).join("\n")

    prompt = <<~PROMPT
Convert these similar code review comments into single, concise engineering rule.
Return ONLY valid JSON object with string fields: id, description, bad_example, good_example.
No markdown. No code fences. No extra text.

Comments:
#{sample}

Output ONLY valid JSON:
{"id":"rule_#{idx}","description":"...","bad_example":"...","good_example":"..."}
PROMPT

    rule = extract_rule_from_response(llm(prompt))
    unless rule
      warn "Rule parse error: could not extract valid structured output"
      next
    end

    # Add metadata
    rule["weight"] = scores.values.sample || 0.5  # placeholder
    rule["version"] = 1
    rule["source_prs"] = items.map { |text| text.match(/PR #(\d+)/)&.[](1) }.compact.uniq
    rule["applies_to"] = infer_applies_to(rule["description"], [])

    cat = determine_category(rule["description"])
    new_rules_by_cat[cat] ||= []
    new_rules_by_cat[cat] << rule
  end

  # Merge with existing
  if incremental
    new_rules_by_cat.each do |cat, new_rules|
      existing_rules_by_cat[cat] ||= []
      # Merge by id – replace if id exists (update version)
      new_rules.each do |nr|
        idx = existing_rules_by_cat[cat].find_index { |er| er["id"] == nr["id"] }
        if idx
          nr["version"] = existing_rules_by_cat[cat][idx]["version"] + 1
          existing_rules_by_cat[cat][idx] = nr
        else
          existing_rules_by_cat[cat] << nr
        end
      end
    end
    save_rules(existing_rules_by_cat)
  else
    save_rules(new_rules_by_cat)
  end

  # Save last processed PR number (max from new PRs)
  if incremental && new_prs.any?
    File.write(LAST_PROCESSED_PR_FILE, JSON.pretty_generate(last_pr: new_prs.map { |p| p["number"] }.max))
  end

  puts "Rules generated/updated. Run review_rules.rb to approve changes."
end

def determine_category(desc)
  desc = desc.to_s.downcase
  return "controllers" if desc.include?("controller")
  return "models" if desc.match?(/model|n\+1|includes|query/)
  return "services" if desc.match?(/service|business|domain/)
  return "tests" if desc.match?(/spec|test|rspec/)
  "global"
end

main(incremental: true)