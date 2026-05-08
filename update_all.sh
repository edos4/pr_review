#!/bin/bash
set -e

echo "1. Extracting new PRs (skips existing)"
ruby scripts/pr_extractor_deep.rb

echo "2. Building reviewer scores"
ruby scripts/build_reviewer_scores.rb

echo "3. Clustering comments"
ruby scripts/cluster_rules.rb

echo "4. Generating/updating rules (incremental)"
ruby scripts/generate_rules.rb

echo "5. Human review of new rules (optional)"
if [ -f .ai/rules_staging/*.yml ]; then
  echo "Run 'ruby scripts/review_rules.rb' to approve new rules"
fi

echo "6. Rebuilding RAG index"
ruby scripts/build_index.rb

echo "Done."