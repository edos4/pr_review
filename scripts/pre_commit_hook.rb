#!/usr/bin/env ruby
# Place in .git/hooks/pre-commit and make executable
changed_files = `git diff --cached --name-only --diff-filter=ACM`.split("\n")
ruby_files = changed_files.grep(/\.rb$/)
exit 0 if ruby_files.empty?

violations_found = false
ruby_files.each do |file|
  puts "Checking #{file}..."
  output = `ruby scripts/rule_checker.rb #{file} 2>&1`
  if $?.exitstatus != 0
    puts output
    violations_found = true
  end
end

if violations_found
  puts "\n❌ Rule violations detected. Commit aborted."
  puts "To bypass: git commit --no-verify"
  exit 1
else
  puts "✅ All rules passed."
  exit 0
end