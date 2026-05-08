#!/usr/bin/env ruby

require "yaml"
require "fileutils"

RULES_DIR = ".ai/rules"
STAGING_DIR = ".ai/rules_staging"

FileUtils.mkdir_p(STAGING_DIR)

Dir.glob("#{RULES_DIR}/*.yml").each do |file|
  cat = File.basename(file, ".yml")
  data = YAML.load_file(file)
  next unless data && data["rules"]
  approved = []
  rejected = []
  data["rules"].each do |rule|
    puts "\n--- Rule #{rule['id']} (category: #{cat}) ---"
    puts "Description: #{rule['description']}"
    puts "Bad example: #{rule['bad_example']}"
    puts "Good example: #{rule['good_example']}"
    print "Accept? (y/n/q to quit): "
    answer = STDIN.gets.chomp
    break if answer == "q"
    if answer == "y"
      approved << rule
    else
      rejected << rule
      puts "  Rejected."
    end
  end
  # Save approved rules back (or to staging)
  if approved.any?
    File.write(File.join(STAGING_DIR, "#{cat}.yml"), { "rules" => approved }.to_yaml)
  end
end

puts "\nApproved rules written to .ai/rules_staging. Run 'cp .ai/rules_staging/* .ai/rules/' to apply."