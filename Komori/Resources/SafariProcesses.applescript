-- A tab is identifiable only if its renderer has exactly one owner.
on run argv
    set wanted to item 1 of argv as integer
    set foundTabs to {}
    set labels to ""
    tell application id "com.apple.Safari"
        if not running then return ""
        with timeout of 3 seconds
            repeat with w in windows
                try
                    set ids to pid of every tab of w
                    set names to name of every tab of w
                    repeat with i from 1 to count of ids
                        set tabPid to item i of ids
                        if tabPid is not missing value and tabPid > 0 then
                            if wanted is 0 then
                                set labels to labels & tabPid & tab & (item i of names) & linefeed
                            else if tabPid is wanted then
                                set end of foundTabs to {w, i}
                            end if
                        end if
                    end repeat
                end try
            end repeat
            if wanted > 0 and (count of foundTabs) is 1 then
                set {theWindow, idx} to item 1 of foundTabs
                set theTab to tab idx of theWindow
                if (pid of theTab) is wanted and (name of theTab) is item 2 of argv then
                    set current tab of theWindow to theTab
                    set index of theWindow to 1
                    activate
                    return "ok"
                end if
            end if
        end timeout
    end tell
    return labels
end run
