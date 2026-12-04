---
title: Accept an Invitation
description: Receiving and accepting workspace invitations
keywords: invitation invite workspace accept decline block email-match magic link
---

## Receiving an invitation

When an admin invites you by email, you receive an invitation email with an **Accept** link and a **Decline** link. Invitations expire after 7 days; if yours has expired, ask the sender to resend it.

## Accepting an invitation

### If you already have an account

Open the link in the email. If you're already signed in, click **Accept invitation** on the page it opens. If you're not, click **Sign in to accept**; the invitation is accepted as soon as you sign in. Either way you land in the workspace or project you were invited to. Your account's verified email must match the address the invitation was sent to.

### If you are new to the app

1. Click the link in the email, then **Create an account to accept**.
2. On the sign-in page, enter the **same email address** the invitation was sent to and complete magic-link registration (you will receive an email to create your account).
3. The invitation is claimed when you create the account: following the emailed link already proved you own the address.

See [Authentication](/docs/user/authentication) for how magic-link sign-in works.

### Email-match guard

Emailed invitations are tied to a specific address. A leaked or forwarded invitation link **cannot be accepted from a different email address** — the guard rejects mismatches before the membership is created.

The one exception: **magic-link invitations** (a shareable URL that an admin copies and distributes, for example in a Slack channel) carry no email address and can be accepted by anyone with the link.

## Declining an invitation

Workspace invitations include a **Decline** link in the email. Clicking it marks the invitation as declined — no account or membership is created. (The "expiring soon" reminder is a different email and links only to **Accept** — decline from the original invitation email.)

Every invitation email also carries a **Don't invite me again** link. It opens a page that asks you to confirm; confirming declines the invitation and stops future invitations from that sender to your address. Only that link can do this: it exists in your email and nowhere else, which is how the app knows it is really you. Blocking is per-sender and per-address, and it needs no account. The decline page reminds you where the link is.

A block stops **delivery only**. It does not cancel or invalidate anything: an invitation link you already have still works while that invitation is valid, and blocking does not stop that person creating invitations or reaching you any other way.

To undo a block, go to **Settings → Blocked senders**. It lists everyone you've blocked from inviting the address you sign in with, and **Allow again** lifts the block — any invitation they already sent you is delivered, and they can invite you again. You can block them again from any invitation email.

Blocks are per-address, so a block you made against a different address than the one you sign in with is not listed here, and a block made before you had an account is — it was keyed on the address all along. If you can't find a block you expect, ask the people who run this app.

---

**Related:** [Workspaces](/docs/user/workspaces)
