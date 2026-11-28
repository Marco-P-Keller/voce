# Voce — Offline Mesh Messenger for iPhone

Voce is a private messenger and friends-only feed that works **without internet, without servers and without a phone number**. Messages travel from iPhone to iPhone over Bluetooth and Wi‑Fi. Every message is end-to-end encrypted, and two people can add a second layer with a **spoken key**: a phrase they agree on out loud that never travels over any network.

## Features

- 1:1 and group chats with text, photos, voice messages, reactions and replies
- Private feed: posts with text and photos, visible only to the contacts or group you choose
- Add contacts by scanning a QR code (in person) or opening an invite link
- Safety numbers to verify contacts
- Spoken key (Argon2id) as a second encryption layer, per chat or group
- Store-and-forward mesh: phones carry sealed messages for others (can be turned off)
- Disappearing messages, read receipts (optional), Face ID lock, privacy cover in the app switcher
- Block, report, offensive-word filter, custom blocked words, Apple Sensitive Content Analysis
- Encrypted backup and restore, delete all data in the app
- English and German

## How it works

| Piece | What it does |
|---|---|
| Identity | X25519 key pair created on the device, stored in the Keychain (this device only) |
| Encryption | Per message: ephemeral X25519 + static X25519 → HKDF-SHA256 → ChaCha20-Poly1305 (Apple CryptoKit). Sender key is encrypted in a header, so carriers can't see who sent it |
| Spoken key | Argon2id (RFC 9106, 64 MiB, 3 passes) over the normalised phrase, salted with the chat's public keys or group ID |
| Mailboxes | HMAC of the pair secret and the day: changes daily, relays can't link it to anyone |
| Envelope | 16-byte ID (dedupe), 14-day TTL, hop limit, 300 KB size limit, proof of work (16–18 bits) |
| Acknowledgement | Envelope carries SHA-256(ack secret); the recipient publishes the secret and every relay deletes its copy |
| Transport | Multipeer Connectivity (Bluetooth, peer-to-peer Wi‑Fi, local Wi‑Fi), random peer ID per launch |

Limits of version 1.0: messages move while the app is open (iOS suspends background apps). There is no internet transport, DHT or Tor routing yet.

## Build

```sh
brew install xcodegen
xcodegen generate
open Voce.xcodeproj
```

Run the tests with `xcodebuild test -scheme Voce -destination 'platform=iOS Simulator,name=iPhone 17 Pro'`.
`scripts/build_strings.py` regenerates the string catalogs, `scripts/make_icon.swift` renders the app icon.

## Website

`docs/` is published with GitHub Pages: [privacy policy](https://marco-p-keller.github.io/voce/privacy.html) · [support](https://marco-p-keller.github.io/voce/support.html)

© 2026 Marco Keller. All rights reserved. The source is published for transparency and review.
