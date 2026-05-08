#!/usr/bin/env ruby

# Loads only rules whose applies_to globs match the given files.
require "yaml"

RULES_DIR = ".ai/rules"

def load_rules_for_files(changed_files)
  rules = []
  Dir.glob("#{RULES_DIR}/*.yml").each do |file|
    data = YAML.load_file(file)
    next unless data && data["rules"]
    data["rules"].each do |rule|
      patterns = rule["applies_to"] || ["**/*"]
      if changed_files.any? { |f| patterns.any? { |p| File.fnmatch(p, f) } }
        rules << rule
      end
    end
  end
  rules
end

changed = ARGV.empty? ? [] : ARGV
puts({ rules: load_rules_for_files(changed) }.to_yaml)