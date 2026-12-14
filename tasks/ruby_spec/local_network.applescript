-- Answers macOS's local network prompt for the app the iOS check runs
-- ruby/spec in (RubySpec::Phone::Simulator), until the check ends it:
--
--   osascript local_network.applescript NAME
--
-- clicks Allow in each prompt of UserNotificationCenter's whose text
-- contains NAME. docs/contributors/design/rubies.md says why.
on run argv
	set appName to item 1 of argv
	repeat
		try
			tell application "System Events" to tell process "UserNotificationCenter"
				repeat with prompt in windows
					if ((value of static texts of prompt) as text) contains appName then click button "Allow" of prompt
				end repeat
			end tell
		end try
		delay 1
	end repeat
end run
