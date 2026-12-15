# Turns prs.json into the program status records (OSC 7501) the PRs tab
# reports, one per line as id, state, kind, title and msg separated by the
# unit separator (0x1f), since the shell would collapse empty tab-separated
# fields. The root record has id "-" and summarizes everything. Each PR in the
# review, fix or ready bucket gets a child record pr/<repo>/<number>:
#   review  blocked (kind question): your review is waiting
#   fix     error: your PR needs something from you
#   ready   done: your PR can be merged
# The root takes the most urgent of those states, or idle when nothing needs
# you.

def clean: gsub("[\u0000-\u001f\u007f-\u009f]"; " ");
def segment: gsub("[^A-Za-z0-9_.+-]"; "-") | .[0:32];
def plural($n; $one; $many): "\($n) \(if $n == 1 then $one else $many end)";

def fix_reason:
  [ (if .review_decision == "CHANGES_REQUESTED" then "changes requested" else empty end),
    (if .build == "FAILURE" then "CI failing" else empty end),
    (if .unresolved > 0 then plural(.unresolved; "unresolved thread"; "unresolved threads") else empty end),
    (if .conflicts then "merge conflicts" else empty end) ]
  | join(", ");

def line($id; $state; $kind; $title; $msg):
  [$id, $state, $kind, ($title | clean | .[0:120]), ($msg | clean | .[0:300])] | join("\u001f");

([.[] | select(.bucket == "review")] | length) as $review
| ([.[] | select(.bucket == "fix")] | length) as $fix
| ([.[] | select(.bucket == "ready")] | length) as $ready
| line("-";
    (if $review > 0 then "blocked" elif $fix > 0 then "error" elif $ready > 0 then "done" else "idle" end);
    (if $review > 0 then "question" else "" end);
    "PRs";
    ([ (if $review > 0 then plural($review; "review requested"; "reviews requested") else empty end),
       (if $fix > 0 then plural($fix; "PR to fix"; "PRs to fix") else empty end),
       (if $ready > 0 then plural($ready; "PR ready to merge"; "PRs ready to merge") else empty end) ]
     | if length == 0 then "No PRs need you" else join(" · ") end)),
  (.[]
   | select(.bucket == "review" or .bucket == "fix" or .bucket == "ready")
   | line("pr/\(.repo_name | segment)/\(.number)";
       ({review: "blocked", fix: "error", ready: "done"}[.bucket]);
       (if .bucket == "review" then "question" else "" end);
       "PR#\(.number) \(.repo_name)";
       (if .bucket == "review" then "Review requested: \(.title) (\(.author))"
        elif .bucket == "fix" then "\(fix_reason): \(.title)"
        else "Ready to merge: \(.title)"
        end)))
