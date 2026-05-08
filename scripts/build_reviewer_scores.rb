#!/usr/bin/env ruby
require "json"

INPUT = "tmp/pr_deep.json"
OUTPUT = "tmp/reviewer_scores.json"

unless File.exist?(INPUT)
  warn "ERROR: #{INPUT} not found. Run pr_extractor_deep.rb first."
  exit 1
end

data = JSON.parse(File.read(INPUT))
scores = Hash.new(0)

data.each do |pr|
  next unless pr["comments"]&.any?
  pr["comments"].each do |c|
    author = c["author"]
    scores[author] += 1 if c["resolved"] && author
  end
end

max = scores.values.max || 1
scores.transform_values! { |v| v.to_f / max }

File.write(OUTPUT, JSON.pretty_generate(scores))
puts "Reviewer scores saved: #{scores.keys.size} authors"