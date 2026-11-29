# List all Exercism tracks, and the progress of each.
# - https://exercism.org/journey 

function __exercism__tracks
    set help 'Usage: exercism tracks [options]

List your progress through exercism\'s tracks.

Options
    -a|--all    Show all tracks; default is tracks you\'ve joined.
    -g|--get    Fetch track configs for all active tracks.
                They are cached in $XDG_CACHE_HOME/exercism/tracks/
    --students  Show the number of students enrolled.'

    argparse --name="exercism tracks" \
        'h/help' 'a/all' 'g/get' 'force' 'students' 'cache-dir' -- $argv
    or return 1

    if set -q _flag_help
        echo $help
        return
    end

    if set -q _flag_cache_dir
        __exercism__tracks__cache_dir
        return
    end

    if set -q _flag_get
        __exercism__tracks__get_configs $_flag_force
        return
    end

    set show_all false
    set -q _flag_all; and set show_all true
    set bar_wid 24
    set labels Track,Joined,Concepts,Exercises,Progress,Bar
    set -q _flag_students; and set labels "$labels,Students"

    __exercism__tracks__get_info $show_all \
    | while read -d , -a fields
        set bar (string repeat -n (math "floor($bar_wid * $fields[-1] / 100)") '=')
        test $fields[-1] -eq 100; and set suffix '!'; or set suffix '>'
        string join ',' $fields (printf '%-*s' (math $bar_wid + 1) "$bar$suffix")
    end \
    | if set -q _flag_students
        set f (status current-filename)
        gum spin --title 'Getting student counts...' -- fish -c "
            source $f
            while read -d , slug rest
                printf '%s,%s,\"%s\"\n' \$slug \$rest (__exercism__tracks__students \$slug)
            end
        "
    else
        cat
    end \
    | mlr --c2p --right --implicit-csv-header \
        label $labels \
        then sort -r Joined -nr Progress -f Track
end

function __exercism__tracks__students -a slug
    if not type -q pup
        echo "This uses pup to parse HTML: https://github.com/ericchiang/pup" >&2
        return 1
    end
    set slug (string replace -a '"' '' $slug)
    set count (__exercism__tracks__cache_dir)/{$slug}/students.json
    set fetch_students true
    if test -r $count
        set fetch_students (jq '(.date | fromdate) < (now - 86400 * 30)' $count)
    end
    if test $fetch_students = "true"
        curl -s https://exercism.org/tracks/{$slug} \
        | pup 'div.students span text{}' \
        | string match -r '\b[\d,]+\b' \
        | jq -rR '{"date": (now | todate), "count": .}' > $count
    end

    jq -r .count $count
end

function __exercism__tracks__cache_dir
    set cache_dir $XDG_CACHE_HOME
    if test -n $cache_dir; or not test -d $cache_dir
        set cache_dir $HOME/.cache
    end
    echo "$cache_dir/exercism/tracks"
end

function __exercism__tracks__get_configs -a force
    set cache_dir (__exercism__tracks__cache_dir)
    set track_slugs

    # invalidate cache after 30 days
    set last_download $cache_dir/latest_download
    if test (count $force) -gt 0; or not test -f $last_download
        set track_slugs (__exercism__tracks__get_slugs)
    else
        set past (cat $last_download)
        set now (date '+%s')
        if test (math $now - $past) -lt (math '30 * 24 * 60 * 60')
            echo "Track configs are relatively up-to-date. Use --force if needed" >&2
            return
        end
        set track_slugs (__exercism__tracks__get_info --slug)
    end

    printf '%s\n' $track_slugs \
    | gum spin --title 'Getting track configs...' -- fish -c "
        while read slug
            set track_dir $cache_dir/\$slug
            set url https://raw.githubusercontent.com/exercism/{\$slug}/refs/heads/main/config.json
            mkdir -p \$track_dir
            curl --output \$track_dir/config.json --silent --location \$url
        end
    "
    echo
    date '+%s' > $last_download
end

# example:
#   __exercism__tracks__get_slugs --inactive --with-config-date | mlr --implicit-tsv-header --t2p label Repo,Date then sort -f Date
# see also __exercism__github_tracks
function __exercism__tracks__get_slugs
    argparse --name="exercism track slugs" '/inactive' '/with-config-date' '/topics' -- $argv
    or return 1

    if set -q _flag_help
        echo "Get track slugs"
        echo "  --inactive          Show inactive tracks (default: active ones)"
        echo "  --with-config-date  Commit date of config.json included in TSV output"
        echo "  --topics            Repo topics included in TSV output"
        return
    end

    set is_active true
    set -q _flag_inactive; and set is_active false

    set with_date false
    set -q _flag_with_config_date; and set with_date true

    set with_topics false
    set -q _flag_topics; and set with_topics true

    gum spin --title 'Getting track slugs...' -- gh api graphql --paginate -f query='
      query($endCursor: String) {
        organization(login: "exercism") {
          repositories(first: 50, isArchived: false, privacy: PUBLIC, after: $endCursor) {
            pageInfo {
              hasNextPage
              endCursor
            }
            nodes {
              name
              repositoryTopics(first: 10) {
                nodes {
                  topic {
                    name
                  }
                }
              }
              object(expression: "HEAD:config.json") {
                ... on Blob {
                  text
                }
              }
              defaultBranchRef {
                target {
                  ... on Commit {
                    history(first: 1, path: "config.json") {
                      nodes {
                        committedDate
                      }
                    }
                  }
                }
              }
            }
          }
        }
      }
    ' --jq '
        .data.organization.repositories.nodes[] 
        | select(.repositoryTopics.nodes as $topics | "exercism-track" | IN($topics[].topic.name))
        | select(.object.text != null) 
        | select((.object.text | try fromjson catch {}) | .active == '{$is_active}') 
        | ( [.name]
            + (if '{$with_date}' then [.defaultBranchRef.target.history.nodes[0].committedDate] else [] end)
            + (if '{$with_topics}' then [.repositoryTopics.nodes | map(.topic.name) | join(",")] else [] end)
        )
        | @tsv
    '
end

function __exercism__tracks__get_info -a show_all
    argparse --name="exercism track info" 's/slug' -- $argv
    or return 1

    set json (__exercism__api_get /tracks)

    if set -q _flag_slug
        echo $json | jq -r '.tracks[].slug'
    else
        echo $json \
        | jq -r --argjson show_all $show_all '
            .tracks[]
            | (.num_learnt_concepts//0) as $c
            | (.num_completed_exercises//0) as $e
            | [
                .slug,
                (if .is_joined then "yes" else "no" end),
                "\($c)/\(.num_concepts)",
                "\($e)/\(.num_exercises)",
                (100 * ($e / .num_exercises) | round)
            ]
            | select($show_all or .[1] == "yes")
            | @csv
        '
    end
end
