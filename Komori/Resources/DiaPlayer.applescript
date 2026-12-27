on run argv
  set targetTab to item 1 of argv
  set scriptText to item 2 of argv
  set rowsOut to ""
  set failedRead to false
  set sep to "	"
  with timeout of 4 seconds
    tell application "/Applications/Dia.app"
      if not running then return ""
      repeat with w in windows
        repeat with t in tabs of w
          try
            set tabKey to (id of t) as text
            if targetTab is "" or targetTab is tabKey then
              set u to URL of t
              if u starts with "https://www.youtube.com/" or u starts with "https://youtube.com/" or u starts with "https://music.youtube.com/" or u starts with "https://www.twitch.tv/" or u starts with "https://twitch.tv/" then
                if scriptText is "focus" then
                  focus t
                  activate
                  return ""
                end if
                set payload to ""
                set errCode to 0
                try
                  set payload to execute t javascript scriptText
                on error number n
                  set errCode to n
                end try
                if payload starts with "{" then
                  set rowsOut to rowsOut & tabKey & sep & payload & linefeed
                else if payload is not "skip" then
                  set site to ""
                  if u contains "youtube.com/watch?" or u contains "youtube.com/live/" or u contains "youtube.com/shorts/" then
                    set site to "youtube"
                  else if u contains "twitch.tv/" and u does not end with "twitch.tv/" and u does not contain "twitch.tv/directory" then
                    set site to "twitch"
                  end if
                  if site is not "" then
                    set activeFlag to "0"
                    if isFocused of t then set activeFlag to "1"
                    set labelText to (title of t) as text
                    if labelText does not contain linefeed and labelText does not contain return and labelText does not contain sep then
                      set rowsOut to rowsOut & tabKey & sep & site & sep & errCode & sep & activeFlag & sep & u & sep & labelText & linefeed
                    end if
                  end if
                end if
              end if
            end if
          on error
            set failedRead to true
          end try
        end repeat
      end repeat
    end tell
  end timeout
  if failedRead and rowsOut is "" then error "Dia media access unavailable"
  return rowsOut
end run
