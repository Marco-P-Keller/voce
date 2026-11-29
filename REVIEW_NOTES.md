# Voce 1.0 – App Review Notes

These notes are pasted into App Store Connect → App Review Information → Notes.
They list every feature in the binary. Update them in the same commit as any feature change.

---

Voce is an offline messenger: no servers, no accounts, no sign-in, so no demo account is needed.

HOW TO TEST (two iPhones, Bluetooth + Wi‑Fi on, no internet needed):
1. Open Voce on both iPhones, enter any name, allow "Local Network".
2. iPhone A: Nearby → Add Contact → My Code. iPhone B: Nearby → Add Contact → Scan → Add Contact.
3. iPhone A: accept the message request.
4. Chat with text, photos, voice, reactions/replies (long-press). Status shows "Delivered".
5. Optional: tap the chat name → Spoken Key, same phrase (12+ chars) on both phones.
6. Feed → + to post to contacts or a group.
Keep Voce open on both phones (no server, no push).

COMPLETE FEATURE LIST (nothing else in the binary; no hidden features, remote config, feature flags or server):
- 1:1 and group chats: text, photos, voice messages (max. 60 s), reactions, replies, copy, delete for me
- Private feed: posts with text and photo, visible only to the chosen contacts or group; like, reply privately, hide, report, delete own post
- Contacts by QR code or invite link (custom URL scheme voce://add/...), message requests (accept/block/report), nicknames, safety-number verification (compare or scan)
- Spoken key: optional second encryption layer from a passphrase both people agree on out loud (Argon2id key derivation, stored in the Keychain)
- Mesh relay: nearby iPhones running Voce carry encrypted messages for others (store-and-forward, 14-day expiry, proof of work, size limit). Can be turned off or limited to charging in Settings.
- Disappearing messages (1 hour / 1 day / 1 week), read receipts (optional), local notifications (previews optional), Face ID / passcode lock, privacy cover in the app switcher
- Encrypted backup export and restore (password protected file)
- Settings → Delete Identity and All Data: deletes everything on the device (there is no server-side account)
- Rating prompt: only Apple's requestReview, after positive moments (e.g. first message delivered). No custom prompts, no incentives.

USER-GENERATED CONTENT SAFEGUARDS (Guideline 1.2):
- Contacts only via QR code in person or a personal invite link. No public directory, no strangers, no public content.
- Block: Chat Info, message requests, posts.
- Report: long-press message, ⋯ on post, Chat Info. Sent by email to marco.p.keller@gmail.com (no server), content removed, optional block. We act on reports promptly.
- Filter: Hide Offensive Words (default on), custom blocked words, Apple Sensitive Content Analysis for photos.

PRIVACY: Data Not Collected. No analytics, tracking or third-party SDKs.

ENCRYPTION: only Apple CryptoKit (X25519, HKDF, ChaCha20-Poly1305, SHA-2, HMAC). Spoken key derived with Argon2id (key derivation, RFC 9106, in Swift). No other crypto libraries.

PERMISSIONS: Local Network/Bluetooth (nearby devices), Camera (QR), Microphone (voice), Face ID (lock), Photos add-only (save photo), local Notifications.

DIFFERENCE TO KRYPTA CHAT (our other app): Krypta is server-based. Voce works without internet or any server over a Bluetooth/Wi‑Fi mesh, with a friends-only feed and spoken keys. No shared code.

Source code: https://github.com/Marco-P-Keller/voce
