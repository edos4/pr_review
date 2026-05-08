#!/usr/bin/env ruby
require "json"
require "net/http"
require "uri"

INPUT = "tmp/pr_deep.json"
OUTPUT = "tmp/rule_clusters.json"
OLLAMA_URL = "http://localhost:11434/api/embeddings"

def embed(text, retries = 3)
  uri = URI(OLLAMA_URL)
  req = Net::HTTP::Post.new(uri, "Content-Type" => "application/json")
  req.body = { model: "nomic-embed-text", prompt: text }.to_json
  res = Net::HTTP.start(uri.hostname, uri.port) { |http| http.request(req) }
  body = JSON.parse(res.body)
  embedding = body["embedding"]

  raise "Embedding API error (HTTP #{res.code}): #{body["error"] || res.body}" unless res.is_a?(Net::HTTPSuccess)
  raise "Embedding missing in API response" unless embedding.is_a?(Array) && !embedding.empty?

  embedding
rescue => e
  retries -= 1
  if retries > 0
    warn "Embedding failed, retrying... (#{e.message})"
    sleep 2
    retry
  else
    raise "Failed to embed comment #{text[0..100].inspect}: #{e.message}"
  end
end

def cosine_similarity(a, b)
  dot = a.zip(b).sum { |x, y| x * y }
  na = Math.sqrt(a.sum { |x| x * x })
  nb = Math.sqrt(b.sum { |x| x * x })
  return 0 if na.zero? || nb.zero?
  dot / (na * nb)
end

unless File.exist?(INPUT)
  warn "ERROR: #{INPUT} not found."
  exit 1
end

data = JSON.parse(File.read(INPUT))
comments = data.flat_map { |pr| pr["comments"] || [] }.map { |c| c["body"] }.compact.uniq
if comments.empty?
  warn "No comments found in #{INPUT}"
  File.write(OUTPUT, "[]")
  exit 0
end

vectors = comments.map { |c| { text: c, vector: embed(c) } }

THRESHOLD = 0.82
clusters = []

vectors.each do |item|
  placed = false
  clusters.each do |cluster|
    sim = cosine_similarity(item[:vector], cluster[:centroid])
    if sim >= THRESHOLD
      cluster[:items] << item[:text]
      n = cluster[:items].size
      cluster[:centroid] = cluster[:centroid].zip(item[:vector]).map { |c, v| (c * (n - 1) + v) / n.to_f }
      placed = true
      break
    end
  end
  clusters << { centroid: item[:vector], items: [item[:text]] } unless placed
end

File.write(OUTPUT, JSON.pretty_generate(clusters.map { |c| c[:items] }))
puts "Clustered #{comments.size} comments into #{clusters.size} groups"