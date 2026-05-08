#!/usr/bin/env ruby

# Basic pattern‑based checker (extend with AST analysis for real use).
require "yaml"
require "json"
require "net/http"
require "uri"

RULES_DIR = ".ai/rules"
OLLAMA_URL = "http://localhost:11434/api/embeddings"

def embed(text)
  uri = URI(OLLAMA_URL)
  req = Net::HTTP::Post.new(uri, "Content-Type" => "application/json")
  req.body = { model: "nomic-embed-text", prompt: text }.to_json
  res = Net::HTTP.start(uri.hostname, uri.port) { |http| http.request(req) }
  JSON.parse(res.body)["embedding"]
end

def cosine_similarity(a, b)
  dot = a.zip(b).sum { |x, y| x * y }
  na = Math.sqrt(a.sum { |x| x * x })
  nb = Math.sqrt(b.sum { |x| x * x })
  return 0 if na.zero? || nb.zero?
  dot / (na * nb)
end

def load_all_rules
  rules = []
  Dir.glob("#{RULES_DIR}/*.yml").each do |file|
    data = YAML.load_file(file)
    rules.concat(data["rules"]) if data && data["rules"]
  end
  rules
end

def check_file(file_path, rules, semantic_threshold: 0.85)
  violations = []
  return violations unless File.exist?(file_path)
  content = File.read(file_path)

  rules.each do |rule|
    bad = rule["bad_example"].to_s.strip
    next if bad.empty?

    # First try substring match (fast)
    if content.include?(bad)
      violations << { rule_id: rule["id"], description: rule["description"], suggestion: rule["good_example"], type: "substring" }
      next
    end

    # Semantic match (slower)
    if defined?(OLLAMA_URL) && rule["bad_example_emb"].nil?
      # Cache embedding per rule (optional)
      begin
        bad_emb = embed(bad)
        content_chunks = content.scan(/.{1,500}/)  # naive chunking
        chunk_embs = content_chunks.map { |ch| embed(ch) rescue nil }.compact
        max_sim = chunk_embs.map { |emb| cosine_similarity(bad_emb, emb) }.max
        if max_sim && max_sim >= semantic_threshold
          violations << { rule_id: rule["id"], description: rule["description"], suggestion: rule["good_example"], type: "semantic", similarity: max_sim }
        end
      rescue => e
        # fallback: ignore semantic errors
      end
    end
  end
  violations
end

file = ARGV[0]
abort("Usage: rule_checker.rb <file>") unless file
rules = load_all_rules
violations = check_file(file, rules)

if violations.any?
  puts "Violations found:"
  violations.each { |v| puts "- #{v[:rule_id]} (#{v[:type]}): #{v[:description]}" }
  exit 1
else
  puts "No violations."
end