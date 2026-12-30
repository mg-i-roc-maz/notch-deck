# Stay signed ad hoc for now, and accept what that leaves open

NotchDeck has no Developer ID, and getting one is put off (#87). Until then the app is signed ad hoc, with a designated requirement that names only the bundle identifier, so that the Privacy permissions survive an update.

What we accept meanwhile:

- **The requirement does not name a publisher.** Another program signed ad hoc with the same identifier could pass for NotchDeck to macOS and inherit its permissions and its Keychain items. It would have to run as the same user already.
- **The app is not notarized** (#83). The first launch needs Open Anyway.
- **An update is trusted because of where it comes from.** It must match the SHA-256 GitHub gives for the release, be newer, name this app and satisfy the requirement of the running one. Whoever controls the repository can still publish one. The last check will name the publisher by itself once the app is signed with a Developer ID.
- **The VPN login is protected by the app, not by its Keychain item** (#86). An item that itself asks for Touch ID needs the data protection Keychain, which refuses an ad hoc app (-34018).

For the VPN login we also decided to keep the TOTP key next to the password: a one-click connection is what the feature is for. The form says, before the first save, that the two together weaken the second factor.

With a Developer ID: sign with a requirement that includes the team, notarize, move the VPN login to an item with `kSecAttrAccessControl` and delete the old one only after the new one has been read back, and replace the administrator process (ADR-0002). macOS will probably ask for the permissions again, so users must be told before that update.
