#!/usr/bin/env ruby

# Iteratively fixes violations using the LLM.
require "yaml"
require "json"
require "open3"
require "shellwords"

MAX_ITER = 3
RULES_DIR = ".ai/rules"
INDEX_FILE = "tmp/pr_index.json"
LLM_COMMAND = ENV.fetch("LLM_COMMAND", "ollama run qwen2.5-coder:7b-instruct-q4_K_M")

def llm(prompt)
  cmd = Shellwords.split(LLM_COMMAND)
  raise "LLM_COMMAND is empty" if cmd.empty?

  out, err, status = Open3.capture3(*cmd, prompt)
  raise "LLM command failed: #{err.strip.empty? ? out.strip : err.strip}" unless status.success?

  out
rescue Errno::ENOENT
  raise "LLM command not found: #{cmd.first}. Install it or set LLM_COMMAND"
end

# Retrieve similar past fixes using RAG
def retrieve_similar_examples(code_snippet, top_k=3)
  return [] unless File.exist?(INDEX_FILE)
  # Call the retrieve_examples.rb script with the snippet
  out, err, status = Open3.capture3("ruby", "scripts/retrieve_examples.rb", code_snippet)
  return [] unless status.success?

  output = out
  output.split("\n").first(top_k * 2).grep(/PR #\d+/)
end

def load_relevant_rules(file)
  rules = []
  Dir.glob("#{RULES_DIR}/*.yml").each do |f|
    data = YAML.load_file(f)
    rules.concat(data["rules"]) if data && data["rules"]
  end
  rules
end

def detect_violations(code, rules)
  violations = []
  rules.each do |rule|
    bad = rule["bad_example"].to_s.strip
    next if bad.empty?
    # Use both substring and semantic (simplified)
    if code.include?(bad)
      violations << rule
    end
  end
  violations
end

# Resolve conflicts by picking highest priority rule (by weight)
def resolve_conflicts(violations)
  # Group by location? Here we just sort by weight descending and unique by rule id
  violations.uniq { |v| v["id"] }.sort_by { |v| -v["weight"].to_f }
end

file_path = ARGV[0]
abort("Usage: auto_fix.rb <file>") unless file_path
abort("File not found: #{file_path}") unless File.exist?(file_path)

code = File.read(file_path)
rules = load_relevant_rules(file_path)

MAX_ITER.times do |i|
  violations = detect_violations(code, rules)
  break if violations.empty?
  resolved = resolve_conflicts(violations)

  puts "Pass #{i+1}: #{resolved.size} violations (after conflict resolution)."

  # Retrieve RAG examples
  examples = retrieve_similar_examples(code)
  rag_context = examples.empty? ? "" : "\nSimilar past fixes:\n#{examples.join("\n")}\n"

  prompt = <<~PROMPT
Fix the following rule violations in the code below.
Rules broken (ordered by priority):
#{resolved.map { |v| "- [#{v['weight']}] #{v['id']}: #{v['description']}" }.join("\n")}
#{rag_context}
Current code:
#{code}

Return the corrected code only, no explanation.
PROMPT

  code = llm(prompt)
  code = code.gsub(/```\w*/, "").gsub(/```/, "").strip
end

puts code