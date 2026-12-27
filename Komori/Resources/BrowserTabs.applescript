-- Safari exposes only tab indices. A media key survives reordering and closing
-- unrelated tabs. Number duplicate copies of the same video within a window.
on safariKey(windowKey, address, seenKeys)
  set saved to AppleScript's text item delimiters
  try
    set AppleScript's text item delimiters to "#"
    set base to text item 1 of address
    if base contains "youtube.com/watch?" then
      set AppleScript's text item delimiters to "?"
      set queryText to text item 2 of base
      set AppleScript's text item delimiters to "&"
      repeat with pair in text items of queryText
        if (contents of pair) starts with "v=" then set base to contents of pair
      end repeat
    end if
    set AppleScript's text item delimiters to "?"
    set base to text item 1 of base
    set AppleScript's text item delimiters to "/"
    if base contains "/" then set base to text item -1 of base
    set AppleScript's text item delimiters to saved
  on error
    set AppleScript's text item delimiters to saved
    error "Invalid media address"
  end try
  set occurrence to 1
  considering case
    repeat with prev in seenKeys
      if (contents of prev) is base then set occurrence to occurrence + 1
    end repeat
  end considering
  set end of seenKeys to base
  return windowKey & "-" & base & "-" & occurrence
end safariKey

on run argv
  set targetTab to item 1 of argv
  set scriptText to item 2 of argv
  set expectedSite to item 3 of argv
  set rowsOut to ""
  set sep to tab
  set frontWindow to true
  with timeout of 4 seconds
    tell application id "__BUNDLE__"
      if not running then return ""
      repeat with w in windows
        set seenKeys to {}
        set tabNumber to 0
        repeat with t in tabs of w
          set tabNumber to tabNumber + 1
          try
            set u to URL of t
            set site to ""
            if u starts with "https://www.youtube.com/" or u starts with "https://youtube.com/" or u starts with "https://music.youtube.com/" then
              if u contains "youtube.com/watch?" or u contains "youtube.com/live/" or u contains "youtube.com/shorts/" then set site to "youtube"
            else if u starts with "https://www.twitch.tv/" or u starts with "https://twitch.tv/" then
              if u does not end with "twitch.tv/" and u does not contain "twitch.tv/directory" then set site to "twitch"
            end if
            if site is not "" and (expectedSite is "" or expectedSite is site) then
              set tabKey to __KEY__
              considering case
                set wanted to targetTab is "" or targetTab is tabKey
              end considering
              if wanted then
                if scriptText is "focus" then
                  if (URL of t) is not u then return ""
                  __FOCUS__
                  set index of w to 1
                  activate
                  return ""
                end if
                set activeFlag to "0"
                if frontWindow and (__ACTIVE__) then set activeFlag to "1"
                if targetTab is not "" and activeFlag is "0" then return ""
                set labelText to (__TITLE__ of t) as text
                set payload to ""
                set errCode to 0
                try
                  set payload to __EXECUTE__
                on error number n
                  set errCode to n
                end try
                if payload is missing value then set payload to ""
                if payload starts with "{" then
                  set rowsOut to rowsOut & tabKey & sep & activeFlag & sep & payload & linefeed
                else if payload is not "skip" then
                  if labelText does not contain linefeed and labelText does not contain return and labelText does not contain sep then
                    set rowsOut to rowsOut & tabKey & sep & site & sep & errCode & sep & activeFlag & sep & u & sep & labelText & linefeed
                  end if
                end if
              end if
            end if
          on error number n
            if n is -1743 or n is -1712 then error "Browser unavailable" number n
          end try
        end repeat
        set frontWindow to false
      end repeat
    end tell
  end timeout
  return rowsOut
end run
