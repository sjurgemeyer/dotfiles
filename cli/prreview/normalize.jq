# Turns search results into prreview's PR records.
#
# Input (slurped): a list of {src, pr}, where src names the search that found
# the PR ("review", "author", "involves" or "scan") and pr is a PullRequest node
# from search.graphql. A PR found by several searches appears several times.
# $me is the GitHub login the records are classified for.
#
# Output: a list of records, one per PR, most recently updated first.
#
# bucket says what the PR needs from $me:
#   review   their review is requested and they haven't reviewed since the
#            last commit
#   fix      their PR has changes requested, failing CI, unresolved threads or
#            merge conflicts
#   ready    their PR is approved, green and up to date with its base
#   waiting  their PR, waiting on someone else (drafts included)
#   fyi      anything else

def build_state:
  (.commits.nodes[0].commit.statusCheckRollup.state // null) as $s
  | if $s == null then "NONE"
    elif $s == "SUCCESS" then "SUCCESS"
    elif ($s == "FAILURE" or $s == "ERROR") then "FAILURE"
    else "PENDING"
    end;

def record($srcs):
  (.author.login // "ghost") as $author
  | ([.latestReviews.nodes[]? | select(.author.login == $me) | .submittedAt] | max) as $my_review
  | (.commits.nodes[0].commit.committedDate // null) as $last_commit
  | ([.latestReviews.nodes[]?.state]) as $states
  | (.reviewDecision == "APPROVED"
      or (.reviewDecision == null
          and ($states | index("APPROVED")) != null
          and ($states | index("CHANGES_REQUESTED")) == null)) as $approved
  | ([.reviewThreads.nodes[]? | select(.isResolved == false)] | length) as $unresolved
  | (.mergeable == "CONFLICTING") as $conflicts
  | ($conflicts or (.baseRef.target.oid != null and .baseRef.target.oid != .baseRefOid)) as $behind
  | build_state as $build
  | ($author == $me) as $mine
  | ($srcs | index("review") != null) as $requested
  | ($my_review != null and ($last_commit == null or $my_review >= $last_commit)) as $reviewed
  | {
      repo:                .repository.nameWithOwner,
      repo_name:           .repository.name,
      number:              .number,
      title:               .title,
      url:                 .url,
      author:              $author,
      updated_at:          .updatedAt,
      draft:               .isDraft,
      head_ref:            .headRefName,
      from_fork:           (.isCrossRepository // false),
      base_ref:            .baseRefName,
      review_decision:     .reviewDecision,
      approved:            $approved,
      build:               $build,
      conflicts:           $conflicts,
      behind:              $behind,
      unresolved:          $unresolved,
      mine:                $mine,
      review_requested:    $requested,
      reviewed_since_push: $reviewed,
      involved:            ($mine or $requested or ($srcs | index("involves") != null)),
      bucket: (
        if $mine then
          if .isDraft then "waiting"
          elif .reviewDecision == "CHANGES_REQUESTED" or $build == "FAILURE"
               or $unresolved > 0 or $conflicts then "fix"
          elif $approved and ($build == "SUCCESS" or $build == "NONE") and ($behind | not) then "ready"
          else "waiting"
          end
        elif $requested and (.isDraft | not) and ($reviewed | not) then "review"
        else "fyi"
        end
      )
    };

map(select(.pr.url != null))
| group_by(.pr.url)
| map(map(.src) as $srcs | .[0].pr | record($srcs))
| sort_by(.updated_at) | reverse
