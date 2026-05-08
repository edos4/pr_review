#!/usr/bin/env ruby
# frozen_string_literal: true

require "json"
require "open3"
require "fileutils"

OUTPUT = "tmp/pr_deep.json"
STATE  = "tmp/pr_state.json"
PR_DIR = "prs"

# Set to false to skip per‑commit diffs (much faster, less API calls)
FETCH_COMMIT_DIFFS = true

FileUtils.mkdir_p("tmp")
FileUtils.mkdir_p(PR_DIR)

BASE_DELAY = (ENV["DELAY"] || "2.0").to_f
REPO = "anomalyco/opencode" || abort("REPO=owner/name required")
ADD_DELAY = false

# Global flag for graceful shutdown
$interrupted = false
trap("INT") do
  $stderr.puts "\n[!] Interrupted. Saving state and exiting..."
  $interrupted = true
end

MAX_RETRIES = 3
RETRY_BACKOFF = [2, 4, 8]  # seconds

def gh_graphql(query, vars = {}, retry_count = 0)
  cmd = ["gh api graphql", "-f query='#{query.gsub("\n", " ")}'"]
  vars.each { |k, v| cmd << "-F #{k}=#{v}" }
  out, err, status = Open3.capture3(cmd.join(" "))

  # Check for transient errors
  if !status.success? && err.include?("HTTP 504")
    if retry_count < MAX_RETRIES
      wait = RETRY_BACKOFF[retry_count]
      $stderr.puts "  [!] HTTP 504 (Gateway Timeout) - retry #{retry_count+1}/#{MAX_RETRIES} after #{wait}s"
      sleep(wait)
      return gh_graphql(query, vars, retry_count + 1)
    else
      raise "gh: HTTP 504 after #{MAX_RETRIES} retries"
    end
  elsif !status.success?
    # Other errors – still raise
    raise err
  end

  JSON.parse(out)
rescue JSON::ParserError => e
  if retry_count < MAX_RETRIES
    wait = RETRY_BACKOFF[retry_count]
    $stderr.puts "  [!] JSON parse error (likely incomplete response) - retry #{retry_count+1}/#{MAX_RETRIES} after #{wait}s"
    sleep(wait)
    retry
  else
    raise
  end
end

def paginate(path, query, vars, extract_nodes)
  results = []
  cursor = nil
  loop do
    return results if $interrupted
    $stderr.puts "  [paginate] Fetching #{path} page (cursor: #{cursor || 'start'})"
    begin
      res = gh_graphql(query, vars.merge(cursor: cursor))
    rescue => e
      $stderr.puts "  [error] Failed to fetch #{path}: #{e}"
      # Depending on error, we might want to skip this PR? For now, re-raise.
      raise
    end
    delay = ADD_DELAY ? BASE_DELAY + rand(2.0..5.0) : 0
    $stderr.puts "  [paginate] Sleeping #{delay.round(1)}s for rate limit"
    sleep(delay)
    data = extract_nodes.call(res)
    break if data.nil?
    results.concat(data["nodes"])
    $stderr.puts "  [paginate] #{path} page received: #{data['nodes'].size} nodes, total so far: #{results.size}"
    break unless data["pageInfo"]["hasNextPage"]
    cursor = data["pageInfo"]["endCursor"]
  end
  results
end

PR_QUERY = <<~GQL
query($owner:String!, $name:String!, $cursor:String) {
  repository(owner:$owner, name:$name) {
    pullRequests(first:20, after:$cursor, states:MERGED, orderBy:{field:UPDATED_AT, direction:DESC}) {
      nodes { number title body mergedAt }
      pageInfo { hasNextPage endCursor }
    }
  }
}
GQL

def fetch_all_prs(owner, name)
  paginate("prs", PR_QUERY, { owner: owner, name: name },
    ->(res) { res.dig("data","repository","pullRequests") })
end

def fetch_comments(owner, name, number)
  query = <<~GQL
  query($owner:String!, $name:String!, $number:Int!, $cursor:String) {
    repository(owner:$owner, name:$name) {
      pullRequest(number:$number) {
        reviewThreads(first:50, after:$cursor) {
          nodes {
            isResolved
            comments(first:50) {
              nodes { body path diffHunk author { login } }
            }
          }
          pageInfo { hasNextPage endCursor }
        }
      }
    }
  }
  GQL
  paginate("threads-#{number}", query, { owner: owner, name: name, number: number },
    ->(res) { res.dig("data","repository","pullRequest","reviewThreads") })
end

def fetch_commits_metadata(owner, name, number)
  query = <<~GQL
  query($owner:String!, $name:String!, $number:Int!, $cursor:String) {
    repository(owner:$owner, name:$name) {
      pullRequest(number:$number) {
        commits(first:100, after:$cursor) {
          nodes {
            commit {
              oid
              message
              author { name date email }
              committer { name date email }
            }
          }
          pageInfo { hasNextPage endCursor }
        }
      }
    }
  }
  GQL
  commits = paginate("commits-#{number}", query, { owner: owner, name: name, number: number },
    ->(res) { res.dig("data","repository","pullRequest","commits") })
  commits.map do |c|
    commit = c["commit"]
    {
      sha: commit["oid"],
      message: commit["message"],
      author: commit["author"],
      committer: commit["committer"]
    }
  end
end

def fetch_commit_diff(owner, name, sha)
  $stderr.puts "    [rest] Fetching diff for commit #{sha[0..7]}"
  cmd = ["gh api", "repos/#{owner}/#{name}/commits/#{sha}"]
  out, err, status = Open3.capture3(cmd.join(" "))
  raise "Failed to fetch commit #{sha}: #{err}" unless status.success?
  commit_data = JSON.parse(out)
  files = commit_data["files"] || []
  files.map do |f|
    {
      path: f["filename"],
      patch: f["patch"],
      additions: f["additions"],
      deletions: f["deletions"]
    }
  end
end

def fetch_commits(owner, name, number)
  metadata = fetch_commits_metadata(owner, name, number)
  return metadata unless FETCH_COMMIT_DIFFS

  metadata.map do |commit|
    diff = fetch_commit_diff(owner, name, commit[:sha])
    commit.merge(diff: diff)
  end
end

def fetch_files(owner, name, number)
  $stderr.puts "  [rest] Fetching files for PR ##{number} (REST, includes patches)"
  cmd = ["gh api", "repos/#{owner}/#{name}/pulls/#{number}/files", "--paginate"]
  out, err, status = Open3.capture3(cmd.join(" "))
  raise "Failed to fetch files for PR ##{number}: #{err}" unless status.success?
  files = JSON.parse(out)
  $stderr.puts "  [rest] Fetched #{files.size} files with patches"
  files.map do |f|
    {
      path: f["filename"],
      patch: f["patch"],
      additions: f["additions"],
      deletions: f["deletions"]
    }
  end
end

def load_state
  return {} unless File.exist?(STATE)
  JSON.parse(File.read(STATE))
end

def save_state(state)
  File.write(STATE, JSON.pretty_generate(state))
end

def pr_file_path(number)
  File.join(PR_DIR, "#{number}.json")
end

def pr_already_processed?(number)
  File.exist?(pr_file_path(number))
end

def save_pr_data(pr_data)
  File.write(pr_file_path(pr_data[:number]), JSON.pretty_generate(pr_data))
end

def main
  repo = REPO
  owner, name = repo.split("/")
  state = load_state
  puts "Starting extraction for #{REPO}"
  puts "Previous state: #{state}" unless state.empty?
  puts "Fetching all merged PRs..."
  prs = fetch_all_prs(owner, name)
  puts "Fetched #{prs.size} PRs total."
  processed_count = 0
  skipped_count = 0
  prs.each_with_index do |pr, idx|
    if $interrupted
      puts "\n[!] Interrupt received – stopping after #{processed_count} new PRs."
      break
    end
    number = pr["number"]
    if pr_already_processed?(number)
      puts "Skipping PR ##{number} – already exists in #{PR_DIR}/"
      skipped_count += 1
      next
    end
    puts "Processing PR ##{number} (#{idx+1}/#{prs.size}): #{pr['title']}"
    puts "  Fetching review threads..."
    threads = fetch_comments(owner, name, number)
    puts "  Fetched #{threads.size} threads."
    puts "  Fetching commits and their diffs..."
    commits = fetch_commits(owner, name, number)
    puts "  Fetched #{commits.size} commits."
    puts "  Fetching changed files (PR total diff)..."
    files = fetch_files(owner, name, number)
    puts "  Fetched #{files.size} files."
    comments = threads.flat_map do |t|
      t["comments"]["nodes"].map do |c|
        body = c["body"]
        next unless body =~ /(should|prefer|avoid|must|don't|do not|use instead)/i
        {
          body: body,
          path: c["path"],
          resolved: t["isResolved"],
          author: c.dig("author", "login")
        }
      end.compact
    end
    puts "  Filtered comments: #{comments.size} relevant comments found."
    pr_data = {
      number: number,
      title: pr["title"],
      merged_at: pr["mergedAt"],
      comments: comments,
      commits: commits,
      files: files
    }
    save_pr_data(pr_data)
    processed_count += 1
    state["last_processed_pr"] = number
    state["last_updated"] = Time.now.iso8601
    save_state(state)
  end
  unless $interrupted
    all_prs = Dir["#{PR_DIR}/*.json"].sort.map { |f| JSON.parse(File.read(f)) }
    puts "Writing combined output to #{OUTPUT} (#{all_prs.size} unique PRs total)..."
    File.write(OUTPUT, JSON.pretty_generate(all_prs))
  else
    puts "\n[!] Partial run completed. Run the script again to resume."
  end
  puts "Done. Processed #{processed_count} new PRs, skipped #{skipped_count} existing ones."
end

main