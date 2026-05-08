#!/usr/bin/env ruby

# Builds an embedding index of all high‑signal comments for retrieval.
require "json"
require "net/http"
require "uri"

INPUT = "tmp/pr_deep.json"
OUTPUT = "tmp/pr_index.json"
OLLAMA_URL = "http://localhost:11434/api/embeddings"

def embed(text, retries = 3)
  uri = URI(OLLAMA_URL)
  req = Net::HTTP::Post.new(uri, "Content-Type" => "application/json")
  req.body = { model: "nomic-embed-text", prompt: text }.to_json
  res = Net::HTTP.start(uri.hostname, uri.port) { |http| http.request(req) }
  JSON.parse(res.body)["embedding"]
rescue => e
  retries -= 1
  if retries > 0
    warn "Embedding failed, retrying... (#{e.message})"
    sleep 2
    retry
  else
    raise "Failed to embed: #{text[0..100]}"
  end
end

unless File.exist?(INPUT)
  warn "ERROR: #{INPUT} not found. Run pr_extractor_deep.rb first."
  exit 1
end

data = JSON.parse(File.read(INPUT))
index = []

data.each do |pr|
  next unless pr["comments"]&.any?
  pr["comments"].each do |c|
    text = c["body"]
    next unless text && !text.empty?
    vector = embed(text)
    index << {
      text: text,
      vector: vector,
      path: c["path"] || "",
      pr: pr["number"]
    }
  end
end

File.write(OUTPUT, JSON.pretty_generate(index))
puts "Indexed #{index.size} comments"