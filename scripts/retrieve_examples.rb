#!/usr/bin/env ruby

# Accepts a query string, returns top similar past comments.
require "json"
require "net/http"
require "uri"

INDEX_FILE = "tmp/pr_index.json"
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

query = ARGV.join(" ")
abort("Usage: retrieve_examples.rb 'your query'") if query.empty?
abort("Index file #{INDEX_FILE} not found. Run build_index.rb first.") unless File.exist?(INDEX_FILE)

q_emb = embed(query)
index = JSON.parse(File.read(INDEX_FILE))

top = index.map do |item|
  score = cosine_similarity(q_emb, item["vector"])
  { text: item["text"], pr: item["pr"], score: score }
end.sort_by { |x| -x[:score] }.first(5)

top.each do |t|
  puts "- PR ##{t[:pr]}: #{t[:text]}"
end