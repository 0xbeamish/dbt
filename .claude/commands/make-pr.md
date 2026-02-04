# Make PR Skill

Create a GitHub Pull Request with auto-generated description and monitor for Claude code review.

## Workflow

### Step 1: Gather Information

Ask the user for:
1. **Branch name**: "What branch would you like to create a PR for?"
2. **Target branch**: "What branch should this PR target? (e.g., main, develop)"

### Step 2: Analyze Changes

Once the user provides the branch information:

1. Switch to the specified branch:
   ```bash
   git checkout <branch_name>
   git pull origin <branch_name>
   ```

2. Get the commit history and changed files:
   ```bash
   git log <target_branch>..HEAD --oneline
   git diff <target_branch>...HEAD --stat
   ```

3. For significant files, read them to understand the changes:
   ```bash
   git diff <target_branch>...HEAD --name-only
   ```

### Step 3: Generate PR Description

Based on the commits and changed files, generate a PR description following this format:

```markdown
## Summary

[2-4 bullet points summarizing the main changes]

### [Section for each major change area]
- Detail 1
- Detail 2

## Test plan
- [ ] Test item 1
- [ ] Test item 2

🤖 Generated with [Claude Code](https://claude.com/claude-code)
```

**Guidelines for description:**
- Group related changes together
- Highlight breaking changes or schema changes
- For dbt models: mention the layer (RAW/Bronze/Silver/Gold) and chain
- For new features: explain the purpose and implementation approach
- Keep it concise but comprehensive

### Step 4: Create the PR

1. Ensure branch is pushed:
   ```bash
   git push origin <branch_name>
   ```

2. Generate a concise PR title (under 70 characters) based on the main change

3. Create the PR:
   ```bash
   gh pr create --title "<title>" --body "<description>" --base <target_branch> --head <branch_name>
   ```

4. Return the PR URL to the user

### Step 5: Monitor for Claude Review

After creating the PR:

1. Check for Claude review workflow:
   ```bash
   gh pr checks <pr_number>
   ```

2. Poll for comments every 60-90 seconds until Claude review completes:
   ```bash
   gh api repos/Artemis-xyz/dbt/pulls/<pr_number>/comments
   gh pr view <pr_number> --json comments,reviews
   ```

3. When Claude review comments appear, present them to the user

### Step 6: Handle Review Feedback

For each code review comment from Claude:

1. **Analyze the feedback**: Determine if it's:
   - A valid suggestion that should be implemented
   - A suggestion that lacks context or is incorrect

2. **Present to user**: Show the comment and your assessment:
   - If you think it's valid: "Claude suggests [X]. I recommend making this change because [reason]. Do you approve?"
   - If you think it lacks context: "Claude suggests [X], but I believe this may lack context because [reason]. Would you like me to offer a rebuttal?"

3. **Wait for user approval** before taking any action

4. **Based on user decision**:
   - **If making changes**:
     - Implement the recommended changes
     - Commit with a descriptive message
     - Push to the branch
   - **If offering rebuttal**:
     - Draft a respectful, factual rebuttal explaining the context
     - Post as a reply to Claude's comment

### Step 7: Request Re-review

After addressing all comments (changes or rebuttals):

1. Summarize what was done in a comment on the PR
2. Tag @claude to request a re-review:
   ```bash
   gh pr comment <pr_number> --body "Changes made:
   - [List of changes/rebuttals]

   @claude Please re-review."
   ```

3. Return to Step 5 to monitor for the new review

## Important Notes

- **Never auto-approve changes** - always get user approval first
- **Be respectful in rebuttals** - focus on facts and context, not disagreement
- **Keep the user informed** - provide status updates during long waits
- **Handle errors gracefully** - if a step fails, explain what happened and suggest next steps

## Example Usage

User: `/make-pr`