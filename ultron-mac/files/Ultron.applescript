-- The Ultron app: starts Ultron, stays in the Dock while it runs, and stops it when you quit.
property root : "@ROOT@"

on begin()
	try
		do shell script quoted form of (root & "/bin/start.sh")
	on error why
		display dialog "Ultron didn't start." & return & return & why buttons {"OK"} default button 1 with title "Ultron" with icon caution
	end try
end begin

on run
	display notification "Starting. The first time takes a minute." with title "Ultron"
	begin()
end run

on reopen
	begin()
end reopen

on idle
	return 3600
end idle

on quit
	try
		do shell script quoted form of (root & "/bin/stop.sh")
	end try
	continue quit
end quit
