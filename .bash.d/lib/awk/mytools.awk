# ~/.bash.d/lib/awk/mytools.awk
BEGIN {
    cat = "Uncategorized"
    in_doc = 0
    doc_desc = ""
}

# 1. Category Header Tracking -- a separator line is "# " followed by
# nothing but dashes/equals to the end of the line. Anchored at both ends
# (^...$) rather than the interval form ("{10,}", at least 10 in a row):
# confirmed against this system's actual /usr/bin/awk (mawk 1.3.4) that
# its interval-expression support is broken for this pattern -- it
# matched a docstring line with only 5 dash/equals characters scattered
# across it, nowhere near 10 consecutive, silently mis-detecting it as a
# new category header. The anchored form needs no interval syntax at all
# and is also a more precise match on what a real separator line actually
# looks like (the *entire* line, not just some run within it).
/^# [-=]+$/ {
    if (prev_line ~ /^# [^=A-Za-z0-9]*[A-Za-z0-9]/ && prev2_line ~ /^# [-=]+$/) {
        cat_name = substr(prev_line, 3)
        sub(/^[ \t]+/, "", cat_name)
        sub(/[ \t#]+$/, "", cat_name)
        if (cat_name != "" && cat_name != "ALIASES" && cat_name != "FUNCTIONS") {
            cat = cat_name
        }
    }
}

# 2. Google Style Block Tracking
/^#######################################/ { 
    if (in_doc == 0) {
        in_doc = 1
        doc_desc = ""
    }
    # If in_doc is 1, it's the closing block. We skip it without wiping doc_desc.
    next 
}

# Capture the very first text line of the block as the short description
/^# [a-zA-Z]/ { 
    if (in_doc && doc_desc == "") {
        doc_desc = substr($0, 3)
    }
}

# Reset block tracking if we hit a blank line or non-comment
/^[^#]/ { 
    if (in_doc && !($0 ~ /^[a-zA-Z0-9_-]+\(\)[ \t]*\{/ || $0 ~ /^alias /)) {
        in_doc = 0
        doc_desc = ""
    }
}

# 3. Match Functions & Aliases immediately following a block. A block whose
# description starts "Deprecated:" is left out of the index.
/^[a-zA-Z0-9_-]+\(\)[ \t]*\{/ {
    if (in_doc && doc_desc != "" && doc_desc !~ /^Deprecated:/) {
        match($1, /^[a-zA-Z0-9_-]+/)
        name = substr($1, 1, RLENGTH)
        # Filters out any function starting with an underscore
        if (name !~ /^_/) {
            print "func\t" cat "\t" name "\t" doc_desc "\t" FILENAME
        }
    }
    in_doc = 0
    doc_desc = ""
}

/^alias [a-zA-Z0-9_-]+=/ {
    if (in_doc && doc_desc != "" && doc_desc !~ /^Deprecated:/) {
        match($0, /^alias [a-zA-Z0-9_-]+/)
        name = substr($0, 7, RLENGTH - 6)
        print "alias\t" cat "\t" name "\t" doc_desc "\t" FILENAME
    }
    in_doc = 0
    doc_desc = ""
}

{
    prev2_line = prev_line
    prev_line = $0
}
