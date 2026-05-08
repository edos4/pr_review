#!/usr/bin/env ruby
require "yaml"
require "json"
require "date"

RULES_DIR = ".ai/rules"
VIOLATION_LOG = "tmp/violations.log"  # append each check

rules_by_category = Hash.new { |h, k| h[k] = [] }
Dir.glob("#{RULES_DIR}/*.yml").each do |f|
  cat = File.basename(f, ".yml")
  data = YAML.load_file(f)
  next unless data && data["rules"]
  rules_by_category[cat] += data["rules"]
end

total_rules = rules_by_category.values.flatten.size
puts "📊 Rule Dashboard"
puts "Total rules: #{total_rules}"
puts "By category:"
rules_by_category.each { |cat, rules| puts "  #{cat}: #{rules.size}" }

# If violation log exists, show top violators
if File.exist?(VIOLATION_LOG)
  violations = File.readlines(VIOLATION_LOG).map(&:chomp)
  puts "\nRecent violations (last 100):"
  violations.last(100).each { |v| puts "  #{v}" }
end

# Generate simple HTML report
html = <<~HTML
<html><body>
<h1>Rule Dashboard</h1>
<p>Total rules: #{total_rules}</p>
<ul>
#{rules_by_category.map { |cat, rules| "<li><b>#{cat}</b>: #{rules.size}</li>" }.join}
</ul>
</body></html>
HTML
File.write("tmp/metrics_report.html", html)
puts "\nHTML report written to tmp/metrics_report.html"