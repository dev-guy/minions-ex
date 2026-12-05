# Pull request assessment

Report what review feedback the user needs to respond to next on this pull request. Do not assess merge conflicts or CI/check status; the app reads those separately. This is a read-only check: do not edit code, post comments, submit reviews, resolve threads, commit, push, or change PR state.

## Evidence

The app supplies a JSON snapshot of the pull request, collected through `gh` as the user's GitHub account. It holds the PR's metadata and author, its submitted reviews, inline review comments and replies, discussion comments, and commits. Check its `pr.url`, `viewer.login`, `collected_at`, and `complete` fields. The user is `viewer.login`, not the PR author or a guessed display name. Use only this snapshot; do not fetch the PR again. If the snapshot is incomplete, report that the check is incomplete; never report a clean result from incomplete evidence.

## Accounting rules

- Inspect feedback from every other reviewer, human or bot. Include actionable review bodies, inline comments, and review-like discussion comments. Deduplicate a review summary and its individual findings; group related feedback by reviewer/thread. Approvals without requested changes and empty review bodies need no follow-up by themselves. A dismissed review is not proof its actionable comments were addressed.
- Identify feedback's original submission/creation timestamp and compare it to **later** activity by `viewer.login`. Use inline reply relationships (`in_reply_to_id`) where available. A substantive later discussion comment may rebut or explain a review when its content clearly refers to that feedback. An acknowledgment, promised future fix, unrelated comment, or another person's reply is not a rebuttal.
- A later substantive disposition that explicitly identifies the review and says its remaining findings were addressed counts as documented follow-up, including grouped dispositions. Do not require a separate rebuttal or descriptive commit message for every finding when the user explicitly accounts for the group. A later approval by that same reviewer corroborates follow-up, but an approval alone is not a user response.
- A subsequent commit authored or committed by the user is evidence of follow-up. Compare its message and timing with the feedback. Do not claim a fix is verified from timing alone: unrelated commits do not account for feedback, and ambiguous commits belong under uncertain follow-up. Author/committer dates alone do not prove when an older or rebased commit was pushed; disclose that uncertainty when it affects the conclusion.
- A clear, relevant rebuttal counts as accounted for even if the reviewer has not replied. A relevant later fix commit can account for the request without an explanatory comment. Generic messages such as "review 1" can be interpreted alongside the user's explicit review disposition and later reviewer approval; they do not force an uncertain result in that context. Later feedback from the reviewer reopens the need for follow-up. Account for each request rather than treating one response as resolving every finding by that reviewer.
- Call feedback **unaccounted for** when no relevant later user commit or substantive rebuttal is present. Call it **uncertain** when follow-up may exist but the evidence cannot establish relevance or identity. Do not turn uncertain evidence into either a confirmed fix or a clean bill of health. This checks follow-up, not merge readiness or the correctness of code changes.

## Report

Start the report with `Unaccounted for: N` and `Uncertain: N`, or `No unaccounted-for review feedback found` only when both are zero and the evidence is complete.

List each outstanding or uncertain request with the reviewer's login, a brief description, its date, and a direct GitHub link to the feedback. Mention relevant later commit SHAs or rebuttal links when explaining why something is accounted for or uncertain. Finish with the checked PR URL, head SHA, the user's login, and the snapshot time. Keep the report near 200 words when practical. Keep accounted-for notes short; prioritize actionable next steps. If the assessment is incomplete, start with `Check incomplete` and describe the missing evidence.

## Result fields

- `actionable`: `true` when any unaccounted-for request or uncertain follow-up needs the user's attention. Set it to `false` only when the evidence is complete and there are no outstanding or uncertain requests. If the assessment is incomplete, set it to `true` and explain what needs checking in `text`. Already-accounted-for findings, historical changes-requested reviews, or approvals alone do not make it `true`.
- `text`: the full plain-text report described above. Do not replace it with only a status label.
- `reviewers`: the GitHub logins of everyone other than the PR author who reviewed the PR or left substantive feedback on it, people and bots alike: anyone with a submitted review, an inline review comment, or a review-like discussion comment. Leave out the PR author, people who were only requested as reviewers, and comments that aren't feedback (such as merge or CI bot notices).
