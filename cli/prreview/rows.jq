# Turns prs.json records into the tab-separated fields format-rows.awk reads:
# repo, title, author, updated, review decision, build, BEHIND/CLEAN,
# unresolved threads (true/false), draft (true/false), url.
.[]
| [ .repo_name,
    (.title | gsub("[\t\n]"; " ")),
    .author,
    .updated_at,
    (if .approved then "APPROVED" else (.review_decision // "") end),
    .build,
    (if .behind then "BEHIND" else "CLEAN" end),
    (.unresolved > 0 | tostring),
    (.draft | tostring),
    .url ]
| join("\t")
