# solidMailer for iOS

[![iOS](https://github.com/solidmailer/solidmailer-ios/actions/workflows/ios.yml/badge.svg?branch=main&event=push)](https://github.com/solidmailer/solidmailer-ios/actions/workflows/ios.yml?query=branch%3Amain+event%3Apush)
[![iOS 17+](https://img.shields.io/badge/iOS-17%2B-126b5c)](SolidMailer.xcodeproj)
[![MIT](https://img.shields.io/badge/license-MIT-126b5c)](LICENSE)

A SwiftUI email client for iPhone, iPad and iPhone Duo. Use [solidMailer](https://www.solidmailer.dev/) or your own mail host. Add multiple accounts and switch between individual folders and **All inboxes**.

## Connect a mailbox

Enter your email address and mailbox password or app password. Choose the protocol and enter the server hostname without a URL path. Use the server name covered by its TLS certificate.

| Account | Incoming | Sending |
| --- | --- | --- |
| solidMailer or JMAP | HTTPS on 443 | JMAP Submission |
| IMAP | TLS on 993 or STARTTLS on 143 | SMTP over TLS on 465 or STARTTLS on 587 |
| POP3 | TLS on 995 or STARTTLS on 110 | SMTP over TLS on 465 or STARTTLS on 587 |

You can leave setup and resume later. The latest settings and passwords for one unfinished account stay in this device’s Keychain until you connect or choose **Clear saved setup**. The eye button shows or hides a password. It starts hidden each time.

For **solidMailer**, enter the mail server hostname and choose JMAP. Generate an [app password](https://github.com/solidmailer/solidmailer/blob/main/docs/CLIENT-ACCESS.md) with JMAP access. The administrator REST API can stay disabled.

For IMAP or POP3, confirm both server names before connecting. By default the SMTP server receives the same login. Use **Advanced settings** for custom ports, another username or separate SMTP credentials. Turn off **Save a copy in Sent** if your provider already saves outgoing messages.

- Tap the mailbox title to switch accounts. Use **Mailboxes** for folders and local drafts.
- Pull down, tap the refresh arrow or press **⌘R** to check the open mailbox, including Sent. In All inboxes, refresh checks every account.
- Tap the mailbox title for **Filter** and the current account’s **Sent** shortcut when supported. Search loaded headers and previews. Load older mail to expand the search.
- Open a message to reply, reply all, forward or save attachments to Files. Swipe a row for read status, starring, archiving or trash where supported.
- Compose with a sender picker, Cc, Bcc, attachments and account signatures. Unsent drafts are saved locally. Removing an account removes its local drafts.
- If a send is interrupted, check Sent before confirming a retry. The warning survives an app restart.
- Choose **Settings → Language** or **Language** during first setup. Search by name and select English, German or the system default. Changes apply immediately. English is the fallback language. Translations live in the [String Catalog](App/Resources/Localizable.xcstrings).

## Privacy and current limits

Credentials are stored in the device Keychain. Account details, local drafts and recent header summaries use iOS file protection and are excluded from backup. The app talks directly to your mail servers. The reader renders plain text, including a local conversion of HTML messages. It does not retrieve remote images.

JMAP requires HTTP Basic authentication over HTTPS, a matching sending identity, submission support and same-origin service URLs. IMAP and POP3 support password or app-password login. Providers requiring interactive OAuth sign-in need additional integration. POP3 only reads the inbox. Read status and stars for POP3 are local. Folder operations depend on server support.

Refresh runs in the foreground. There is no push service. Reading uncached content requires a connection. Incoming messages are limited to 25 MiB. Outgoing attachments share a 15 MiB limit. Your provider may set smaller limits.

## Build in Xcode

Open **SolidMailer.xcodeproj** on a Mac. Select the **SolidMailer** scheme and an iOS 17 or newer simulator, then press **⌘R**. The project includes the Swift package sources in [Vendor](Vendor/README.md). No setup script or developer account is required for simulator builds.

To clone and open from Terminal, run the following commands.

```sh
git clone https://github.com/solidmailer/solidmailer-ios.git
cd solidmailer-ios
open SolidMailer.xcodeproj
```

To run on a personal device, choose your development team and a unique bundle identifier under **Signing & Capabilities**. Press **⌘U** to run unit and interface tests. To explore two sample accounts, add `--sample-inboxes` under **Edit Scheme → Run → Arguments** for a Debug build.

## Check the app

```sh
python3 Scripts/check-strings.py
./Scripts/check.sh phone tablet
./Scripts/check.sh duo
```

The Duo check needs Xcode 27.1 or later and an installed iPhone Duo simulator runtime. The test script creates disposable simulators, trusts a short-lived test CA in those simulators and removes them afterward. The TLS fixtures listen only on loopback. Test messages stay inside the fixture.

## License

The iOS client is [MIT licensed](LICENSE). See [third-party notices](App/Resources/Notices.txt) for the mail libraries. The [solidMailer server](https://github.com/solidmailer/solidmailer) has its own license.
