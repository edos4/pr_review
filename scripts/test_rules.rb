#!/usr/bin/env ruby
require "yaml"

RULES_DIR = ".ai/rules"
GOOD_DIR = "test/fixtures/good"
BAD_DIR = "test/fixtures/bad"

def load_rules
  rules = []
  Dir.glob("#{RULES_DIR}/*.yml").each do |f|
    data = YAML.load_file(f)
    rules.concat(data["rules"]) if data && data["rules"]
  end
  rules
end

def check_file_simple(file, rules)
  content = File.read(file)
  violations = []
  rules.each do |r|
    bad = r["bad_example"].to_s.strip
    next if bad.empty?
    violations << r["id"] if content.include?(bad)
  end
  violations
end

rules = load_rules
passed = 0
failed = 0

Dir.glob("#{GOOD_DIR}/**/*.rb").each do |file|
  violations = check_file_simple(file, rules)
  if violations.empty?
    puts "✓ #{file}"
    passed += 1
  else
    puts "✗ #{file} – violations: #{violations.join(', ')}"
    failed += 1
  end
end

Dir.glob("#{BAD_DIR}/**/*.rb").each do |file|
  violations = check_file_simple(file, rules)
  if violations.any?
    puts "✓ (expected) #{file}"
    passed += 1
  else
    puts "✗ #{file} – expected violations but found none"
    failed += 1
  end
end

puts "\nPassed: #{passed}, Failed: #{failed}"
exit failed == 0 ? 0 : 1