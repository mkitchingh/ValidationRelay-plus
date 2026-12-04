# Validation Relay+

Originally a fork of [JJTech's ValidationRelay](https://github.com/JJTech0130/ValidationRelay),
based on his v1.8 release. This app is based off his work. This fork keeps a
relay iPhone registering after Apple's October 2026 change and stays compatible
with the current OpenBubbles release, with safeguards so the identity it uses
doesn't get lost.

It also includes the reliability fixes from
[Xare123's pull request #17](https://github.com/JJTech0130/ValidationRelay/pull/17),
which hasn't been merged into the original JJTech release. His commits are applied
on top of v1.8 under his name.

<p align="center">
  <img src="docs/relay-plus-screen.png" width="300" alt="Relay+ settings screen">
  <br>
  <em>The app's one screen (UI mockup; the code, serial and UUID are examples).</em>
</p>

## What's different from the original

- **Current OpenBubbles compatibility.** Updated for the 11/1/2026 OpenBubbles
  release.
- **Report as Mac.** Apple's October 2026 change means a relay has to present a
  Mac identity to register. New installs have this on and register as a Mac. An
  existing registration keeps working with it off, so updating doesn't disturb
  one that already works. It still registers your phone number. 
- **The identity stays the same.** It's created once and kept. Apple
  activates each serial number only once, so if the identity is lost or
  changed, registrations made with it stop renewing and must be done again.
- **Backup and restore.** **Copy Identity** copies the serial number and UUID
  so you can store them somewhere safe. **Enter Identity** restores them, for
  example after reinstalling the app.
- **Confirmations.** Generating a new identity and resetting the registration
  code both ask first. Resetting the code also creates a new identity, because
  a new registration needs one.
- **Alerts.** Optional email alerts through a free healthchecks.io check if
  the relay goes offline or hits a problem. See [Alerts](#alerts).
- **New icon.** <img src="docs/relay-plus-icon.png" width="28" align="top" alt="">
  A crate with a green plus, so it's easy to tell apart from the original app.
- **Update notice.** The app shows when a new release is out, with a link to
  the release notes and one-tap install through TrollStore. See
  [Updating](#updating).
- **Reliability fixes** (Xare123, PR #17). Validation errors and timeouts
  are handled instead of crashing the app, reconnects are more dependable,
  low-level memory leaks are fixed, and the registration secret is kept in
  the Keychain and left out of the log. Custom relay addresses must start
  with `wss://`.
- **Automatic builds.** GitHub Actions builds `ValidationRelay.tipa` on every
  push.

## Install

Requires an iPhone with [TrollStore](https://ios.cfw.guide/installing-trollstore/).

1. Download **[ValidationRelay.tipa](https://github.com/mkitchingh/ValidationRelay-plus/releases/latest/download/ValidationRelay.tipa)**
   (always the latest release). Do this on the iPhone, or AirDrop the file to it.
2. Open the `.tipa` with TrollStore and tap **Install**. It installs over the
   original app and keeps its settings and registration code. On the home
   screen it shows as **Relay+**.
3. Open the app, tap **Copy Identity**, and save it somewhere safe.

All releases are on the [Releases page](https://github.com/mkitchingh/ValidationRelay-plus/releases).

To build it yourself on a Mac with Xcode, install `ldid` (`brew install ldid`)
and run `./build.sh`.

## "Report as Mac" option

Apple's October 2026 change means a relay has to present a **Mac** identity to
register. The app generates and stores one, and keeps it. It still registers you phone number. 

**Report as Mac** controls whether that identity is reported:

- **New installs** have it **on** and spoof a Mac registration code where needed. It will still register your phone number. Nothing to set up. Leave it enabled. 
- **Existing registrations** have it **off**, so updating doesn't disturb a
  registration that already works. Leave it off while it's working. If you run into errors, enable it. 
- If you need to register again from scratch, turn it on and tap **Reset
  Registration Code**.

Apple activates each serial only once, so tap **Copy Identity** and keep the
serial and UUID somewhere safe.

Buttons under **Identity settings**:

- **Copy Identity** — copies the serial and UUID. Save them; this is your backup.
- **Enter Identity** — restores a saved identity, for example after reinstalling
  or moving to a new phone, so you don't have to register again.
- **Generate New Identity** — makes a fresh one. You'll have to register again,
  because Apple activates each serial only once.

## Alerts

Validation Relay+ can email you when something goes wrong, through a free
[healthchecks.io](https://healthchecks.io) account. It stays quiet when
everything is working.

1. Create a free account at [healthchecks.io](https://healthchecks.io) and add a
   check. Set **Period** to 5 minutes and **Grace Time** to 5 minutes. The
   defaults (1 day and 1 hour) are much too slow and would delay alerts by a day.
2. Copy the check's ping URL (it looks like `https://hc-ping.com/...`).
3. In the app, paste it into **Alerts** and tap **Send Test**. The check should
   show as up on healthchecks.io. Send Test only confirms the connection; it
   doesn't send an email.

While the relay is connected, the app checks in every 5 minutes. You get one
email when something goes wrong, and one when it recovers:

- **Check-ins stop:** the app was closed or killed, or the phone is off or
  offline. healthchecks.io alerts after 10 minutes without a check-in.
- **Alert from the app, with the reason:**
  - The relay has been disconnected from its server for 5 minutes straight.
  - Validation data failed twice in a row.
  - The app couldn't read the device identifiers OpenBubbles asked for.
  - The relay issued a new registration code, so OpenBubbles needs the new one.

Short disconnects are normal, especially on Beeper's relay, and the app
reconnects on its own, so they don't alert. After an outage, the recovery
email goes out once the relay has been connected for 2 minutes.

Leave the field blank to turn alerts off. Any heartbeat service that takes a
ping URL works for check-ins; the alerts from the app use healthchecks.io's
`/fail` URL.

## Updating

Once a day the app checks GitHub for a newer release. To check right away, tap
**Check for Updates** at the bottom of the screen. If there is a newer release,
a row appears at the top of the screen with **Release Notes** and **Update**. Read the
release notes first: some updates need a setting changed or a new code entered.

**Update** installs through TrollStore, which needs one setting:

1. Open TrollStore, go to **Settings**, and turn on **URL Scheme Enabled**.
   It's off by default.
2. The first time you turn it on, TrollStore rebuilds the icon cache. The screen
   goes blank for a moment and TrollStore moves to the last spot on your Home
   Screen. This is normal.

If TrollStore opens and nothing happens, that setting is off. You can also tap
**Download .tipa Instead** and install it as in [Install](#install).

After the update, reopen Validation Relay+. The relay is offline until you do.

The check is a single request to GitHub's public API. Nothing about you
or your relay is sent.

## Related

[registration-relay-selfhost](https://github.com/mkitchingh/registration-relay-selfhost) — a self-hosted, drop-in replacement for Beeper's registration relay. Run your own instead of depending on Beeper's.
