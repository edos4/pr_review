#!/usr/bin/env ruby
require "yaml"

RULES_DIR = ".ai/rules"
OUT_DIR = "exported_linters"

def rubocop_format(rule)
  # Example: creates a custom cop template
  cop_name = rule["id"].split("_").map(&:capitalize).join
  <<~RUBY
# lib/rubocop/cop/#{cop_name}.rb
module RuboCop
  module Cop
    class #{cop_name} < Base
      MSG = '#{rule["description"]}'
      def on_send(node)
        # your pattern matching here
      end
    end
  end
end
RUBY
end

def eslint_format(rule)
  {
    rule_id: rule["id"],
    description: rule["description"],
    message: rule["bad_example"],
    severity: "error"
  }.to_json
end

def ruff_format(rule)
  {
    code: rule["id"].upcase,
    message: rule["description"],
    example: rule["bad_example"]
  }.to_json
end

FileUtils.mkdir_p(OUT_DIR)
Dir.glob("#{RULES_DIR}/*.yml").each do |file|
  data = YAML.load_file(file)
  next unless data && data["rules"]
  data["rules"].each do |rule|
    case ARGV[0]
    when "rubocop"
      File.write("#{OUT_DIR}/rubocop_#{rule['id']}.rb", rubocop_format(rule))
    when "eslint"
      File.write("#{OUT_DIR}/eslint_#{rule['id']}.json", eslint_format(rule))
    when "ruff"
      File.write("#{OUT_DIR}/ruff_#{rule['id']}.json", ruff_format(rule))
    else
      puts "Usage: export_to_linter.rb [rubocop|eslint|ruff]"
      exit 1
    end
  end
end
puts "Exported to #{OUT_DIR}/"