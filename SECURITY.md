# Security

## Reporting a problem

Please don't report security problems in a public issue.

Use GitHub's private reporting instead: open the repo's [Security tab](https://github.com/notcodesid/pixlo/security) and choose **Report a vulnerability**. If that button isn't there, write to the address on [Pixlo's support page](https://pixlo-mocha.vercel.app/support).

It helps to include:

- what the problem is and what someone could do with it,
- the steps to reproduce it,
- the app version and build (shown in TestFlight or the App Store), or the commit you built from.

You'll get a reply as soon as possible, and credit in the fix if you'd like it.

## What's in scope

- The Pixlo iOS app in this repo.

Pixlo has no account and no server, and camera frames are studied on the phone. Purchases go through Apple and RevenueCat; problems in those services should be reported to them.

## Keys in this repo

The RevenueCat keys in `Subscriptions.swift` are public SDK keys, made to ship inside the app. They are not secrets. If you find anything in the repo or its history that looks like a real secret, please report it the same way.

## Supported versions

Only the latest release gets security fixes.
