# PR Rule Extractor & Enforcer

Transform merged PR discussions into structured, enforced engineering rules that your AI coding assistant (OpenCode + DeepSeek) follows automatically.

**What it does:**
- Extracts review comments, threads, commits, and file patches from merged PRs via GitHub GraphQL.
- Filters only high‑signal feedback (phrases like *should*, *prefer*, *avoid*, *must*).
- Clusters similar comments using embeddings, eliminating duplicate “rules”.
- Generates concise, structured YAML rules (id, description, good/bad example, weight) using an LLM.
- Weights rules by reviewer authority and resolution status.
- Loads only the rules relevant to the files you’re changing (context‑aware).
- Retrieves similar past PR examples (RAG) to guide code generation.
- Runs an auto‑fix loop that detects violations and iteratively refactors code before PR creation.
- Feeds every new merged PR back into the loop for continuous learning.

**✨ New Features (All Integrated)**
- **Rule versioning & incremental updates** – only processes new PRs, rules store source PRs and version numbers.
- **Semantic violation detection** – uses embeddings to catch rule violations even when code differs from the bad example.
- **Automatic `applies_to` inference** – suggests file glob patterns based on comment origins.
- **Pre‑commit hook** – blocks commits that violate rules.
- **Conflict resolution** – prioritizes rules by reviewer weight and automatically resolves contradictions.
- **Metrics dashboard** – generates CLI and HTML reports on rule usage and violations.
- **Rule testing framework** – unit‑test rules against good/bad code fixtures.
- **Export to standard linters** – convert rules to RuboCop, ESLint, or Ruff formats.
- **Human‑in‑the‑loop review** – approve/reject generated rules before they are saved.
- **RAG for auto‑fix** – retrieves similar past fixes to improve LLM repair suggestions.

---

## Prerequisites

1. **Ruby 3+** with `json`, `yaml`, `net/http`, `open3` (stdlib).
2. [GitHub CLI](https://cli.github.com/) (`gh`) authenticated.
3. [Ollama](https://ollama.com/) with `nomic-embed-text` (or an OpenAI key for embeddings).
4. **DeepSeek API** (or any LLM reachable via CLI) for rule generation and auto‑fix.
5. (Optional) Fine‑tuned model – but the suite works fine with just DeepSeek.

No extra gems required – all scripts use Ruby standard library.

---

## Setup

### 1. Clone this repository and give scripts execution permission

```bash
chmod +x scripts/*.rb scripts/*.sh

### 2. Configure repository

Edit pr_extractor_deep.rb and set the REPO constant to your own (e.g., "myorg/myrepo").

### 3. Run the full extraction & rule generation pipeline
```
## One‑time: extract all historical PRs
ruby scripts/pr_extractor_deep.rb

## Build reviewer authority scores
ruby scripts/build_reviewer_scores.rb

## Cluster similar comments
ruby scripts/cluster_rules.rb

## Generate rules (incremental by default – only new PRs)
ruby scripts/generate_rules.rb

## (Optional) Review new rules before saving
ruby scripts/review_rules.rb

## Build RAG index for retrieving examples
ruby scripts/build_index.rb
```

After the first run, you can simply run ./scripts/update_all.sh to incrementally process new PRs and update rules.

#### Scripts Overview
pr_extractor_deep.rb	Downloads PRs, comments, commits, diffs. Saves to prs/*.json and tmp/pr_deep.json.
build_reviewer_scores.rb	Computes authority weight (0..1) for each reviewer based on resolved comments.
cluster_rules.rb	Embeds comments and groups similar ones using cosine similarity (>0.82 threshold).
generate_rules.rb	Calls LLM to turn each cluster into YAML rule. Stores version, source PRs, inferred applies_to. Supports incremental mode.
review_rules.rb	Interactive approval of newly generated rules before they are written to .ai/rules/.
build_index.rb	Creates embedding index of all high‑signal comments for RAG retrieval.
retrieve_examples.rb	Given a query, returns top 5 similar past comments (from the index).
rule_checker.rb	Checks a file for violations using both substring and semantic (embedding) detection.
auto_fix.rb	Iteratively fixes violations using LLM + RAG examples + conflict resolution.
load_rules.rb	Returns only the rules that apply to given changed files (context‑aware).
pre_commit_hook.rb	Git hook – runs rule_checker.rb on staged files, aborts commit on violations.
export_to_linter.rb	Converts rules to RuboCop, ESLint, or Ruff format.
test_rules.rb	Runs unit tests using good/bad code fixtures.
metrics_dashboard.rb	Prints stats and generates HTML report on rules and violations.
update_all.sh	Runs the full incremental pipeline (extract → scores → cluster → generate → reindex).
```

### Usage Examples
### Check a file for rule violations
bash
```
ruby scripts/rule_checker.rb app/models/user.rb
```

### Automatically fix violations
bash
```
ruby scripts/auto_fix.rb app/controllers/posts_controller.rb > fixed.rb
```

### Retrieve similar past examples (RAG) for a code snippet
bash
```
ruby scripts/retrieve_examples.rb "avoid N+1 queries by using includes"
```

### Load only rules relevant to changed files
bash
```
ruby scripts/load_rules.rb app/models/user.rb app/controllers/posts_controller.rb
```

### Pre‑commit hook installation
bash
```
cp scripts/pre_commit_hook.rb .git/hooks/pre-commit
chmod +x .git/hooks/pre-commit
```

### Export rules to RuboCop
bash
```
ruby scripts/export_to_linter.rb rubocop
# Exported rules appear in exported_linters/
```

### Run rule tests (create test/fixtures/good/ and test/fixtures/bad/ with example files)
bash
```
ruby scripts/test_rules.rb
```

### Generate metrics dashboard
bash
```
ruby scripts/metrics_dashboard.rb
# Opens tmp/metrics_report.html in browser
```

## Configuration
### Incremental mode

generate_rules.rb runs incrementally by default. It uses tmp/last_processed_rule_pr.json to only process PRs newer than the last run. Set incremental: false in the script to rebuild all rules from scratch.

### Semantic detection threshold

In rule_checker.rb, adjust semantic_threshold: 0.85 to make semantic matching stricter or more permissive.

### Conflict resolution

auto_fix.rb resolves conflicts by sorting violations by rule["weight"] (higher weight wins). Weights are derived from reviewer scores. You can manually override weights in .ai/rules/*.yml.

### applies_to inference

When generating a rule, the script looks at the file paths of source comments. If 70% or more come from the same subdirectory (e.g., app/controllers), it automatically adds "app/controllers/**/*" to applies_to. You can edit this manually after generation.

### Continuous Learning Workflow

    A PR is merged on GitHub.

    Run ./scripts/update_all.sh (or set up a cron / GitHub Action).

    New comments are extracted → clustered → LLM generates new/updated rules.

    Run review_rules.rb to approve them.

    Future code generation and auto‑fixes use the updated rule set.

### Troubleshooting

    Ollama not responding: Ensure nomic-embed-text is pulled and the service is running: ollama pull nomic-embed-text && ollama serve.

    GitHub API rate limits: The scripts add automatic delays. Increase BASE_DELAY in pr_extractor_deep.rb if needed.

    LLM calls fail: Replace deepseek chat in llm() methods with your own command (e.g., ollama run llama3).

    No comments extracted: Check that your PRs contain review comments with phrases like “should”, “prefer”, “avoid”, etc. The filter is case‑insensitive but requires those keywords.