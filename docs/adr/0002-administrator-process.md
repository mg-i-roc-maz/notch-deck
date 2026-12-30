# Keep AuthorizationExecuteWithPrivileges until the app has a stable signature

Changing `/etc/hosts` and flushing the DNS cache need root. NotchDeck starts one administrator process with `AuthorizationExecuteWithPrivileges`, which Apple deprecated in 10.7 and which is looked up at run time.

The replacement is a helper registered with `SMAppService`. macOS ties a helper to the Developer ID that signed the app, and NotchDeck is signed ad hoc: each update would look like a different app. So the call stays until #87 gives the app a stable signature, and is replaced then.

Meanwhile the process is bounded: every request has a time limit and runs off the main thread, the process ends after five minutes without use, and `/etc/hosts` is read again after a failure to say what really happened.

If a macOS release removes the call, these two features stop with a message and the rest of the app is not affected.
