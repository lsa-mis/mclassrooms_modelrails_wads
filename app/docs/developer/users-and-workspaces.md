---
title: Users and Workspaces
description: The three levels everything belongs to — a person (User), their own workspace, and an organization's workspace — and the words every fork uses for them
keywords: identity user workspace tenant membership role current-workspace personal organization account tiers switcher WORKSPACE_ON_SIGNUP access requests ACCESS_REQUESTS code of conduct CODE_OF_CONDUCT agree terms
---

# Users and Workspaces

This page names the three-tier identity and account model **that already exists** in this template. Its correctness was built in; this document makes it visible to forks.

> **Model vs. surfaces.** The *model* below — `User`, `Workspace`, `Membership` — is built and verified, and so are the two *surfaces* named here: identity lives at `/workspaces` (your workspaces, opening with who you are) and `/settings`, and the context switcher heads the sidebar on every workspace page (above the section tabs on a phone).

## The three tiers

The model separates identity (who you are) from tenancy (where your data lives). There are three legible tiers:

| Tier | Entity | Where you reach it | What it holds |
|---|---|---|---|
| **Identity** (the human) | `User` | `/workspaces` (home) + `/settings` | login, avatar, preferences, linked logins — *account-independent* |
| **Your workspace** (your own tenant) | `Workspace` (auto-created, growable) | the context switcher; default landing in solo apps | your individual scoped data; can grow into a team |
| **Organization workspace** (shared tenant) | `Workspace` | the context switcher | a team's scoped data, many members + roles |

A **context switcher** sets `Current.workspace`. Identity (`/workspaces`, `/settings`) is reachable from any context and belongs to none of them.

## Identity vs. tenancy

Identity is **user-scoped and account-independent.** A `User` record holds login credentials, avatar, preferences, and linked OAuth logins. None of that is workspace-specific — it travels with the person, not the context.

Tenant data is **workspace-scoped.** Business objects, records, and collaboration all live inside a `Workspace`. The `Tenanted` concern and `Current.workspace` enforce that boundary at the query and access level. Switching workspace context changes which data you see; your identity settings remain constant.

## One Workspace, two flavors

There is a single `Workspace` model for both your own workspace and an organization workspace. They differ only in how they were created and how many members they have — not in their data structure.

When a new user signs up under the `personal` preset, the auto-created workspace is flagged `personal: true` and recorded as the user's `personal_workspace_id`. That flag marks the starting point — it does not cap membership. "Your workspace" can grow into a team. "Graduation" to an organization is a transfer or scale path, not a new model entity.

`Membership` joins `User` to `Workspace` with a `Role`. Every user is a member of every workspace they can access, including their own.

## Canonical vocabulary

These are the correct terms. Use them in UI copy, docs, and code comments. "Account" is an overloaded word that means the human in one context and the tenant in another — retire it for tenant concepts.

| Concept | Canonical term | Avoid |
|---|---|---|
| The human / login | **User** | "account" (as a tenant) |
| The tenant container | **workspace** | "account", "org", "team" (as the model entity) |
| Your auto-created workspace | **your workspace** | "personal workspace" (it can grow — "personal" lies) |
| A multi-member tenant | **organization workspace** | "team", "company" (pick one later; don't bake it into model names) |
| The active-context selector | **context switcher** | "workspace selector", "account switcher" |
| Settings about you | **identity settings** (at `/settings`) | "account settings" (when meaning the person) |
| Settings about a workspace | **workspace settings** (reached via the switcher) | "account settings" (when meaning the tenant) |

## Password lifecycle

A password is optional (`has_secure_password validations: false`); the passwordless flows are primary, and every password surface is absent unless `AUTH_PASSWORDS=enabled` ([Security § Password sign-in](/docs/developer/security)). When one exists, three rules govern its removal and its checks, all on `User`.

**`remove_password!` tears down password authentication as one unit** — the email authentications, the digest, and whatever the caller needs committed alongside (session revocation, via the block) — and returns whether *this* caller performed the removal. Two details are load-bearing:

- The `reload` at the top of the transaction is the concurrency guard (#826). A second request that loaded the user before the first removal committed still holds the old digest in memory; its `update!` would issue a real UPDATE, satisfy `saved_change_to_password_digest?`, and write a second `user.password_removed` audit row. Re-reading inside the transaction — where the write lock is already held, so the read is current — makes the second caller a no-op instead.
- It uses `save!(validate: false)`, not `update_columns` and not `update!`. `update_columns` silently skips callbacks, and the strict audit row and the post-commit notifier are the point of taking the callback path (#813). `validate: false` drops full-record validation so a record that drifted invalid for reasons unrelated to credentials — an attachment allowlist tightening, say — cannot hold the removal hostage (#820).

**Every digest-touching path notifies** (settings change, reset, removal): the notifier hangs on the model, not the controllers, so no path can forget. The audit row is strict-tier and the notice is post-commit; see [Architecture § Activity Tracking](/docs/developer/architecture) for why those two sit on different callbacks.

**Lockout** is `MAX_FAILED_ATTEMPTS` (5) failed logins, held for `LOCK_DURATION` (1 hour); `register_failed_login!`, `register_successful_login!` and the operator control `unlock!` are the only writers of the counter.

**The Have I Been Pwned check runs before `save`**, outside the write transaction — see [Architecture § Concurrency](/docs/developer/architecture) for the timing and [Security § Password Security](/docs/developer/security) for its fail-open posture.

## Access requests

An invite-only instance can let strangers ask to be let in. Set
`ACCESS_REQUESTS: "on"` under `env.clear` in `config/deploy.yml` and the home
page and the check-your-email page link to a request form; an operator admits
or declines each request at `/operations/access_requests`. A fork with its own
home page shows the link when `access_requests_offered?` is true. It is off by
default because the solo and single-tenant presets choose invite-only to keep
strangers out, and a form anyone can reach changes that promise.

- **Invite-only only.** The app refuses to boot with `ACCESS_REQUESTS=on` and
  `SIGNUP_MODE=open`: open sign-up has no waitlist to join.
- **Admitting is permission to sign up, nothing more.** The person registers
  with the emailed sign-in link and gets the workspace the preset gives any new
  user; an operator never places them in a workspace. If the 15-minute link
  expires, signing in with the admitted address sends a new one.
- **An optional note.** The form takes up to 500 characters on what the person
  would use the app for; operators see it in the list.
- **Admitting an address that already has an account** removes the request,
  sends no email, and tells the operator.
- **One answer for every address.** The form says the same thing whether the
  address is new, already asked, declined, or already has an account, and it
  sends no email, so it cannot be used to learn who has an account.
- **Google and GitHub sign-up stays closed to admitted addresses.** An admitted
  person registers with the magic link; the registration email says so.
- **Operators get a daily digest.** One email with a count and a link, never an
  address, only when something new arrived. `ACCESS_REQUEST_DIGEST_SCHEDULE`
  sets the time (default `every day at 9am`).
- **Requests are deleted 180 days after their decision** by a daily job; an
  undecided request is deleted 180 days after it was made.

## Code of conduct

An app can ask everyone who signs in to agree to its code of conduct before
they use it. Set `CODE_OF_CONDUCT: "on"` under `env.clear` in
`config/deploy.yml`. It is off by default, and while it is off nobody is asked
anything and `/code-of-conduct` returns 404.

With it on, a signed-in person who hasn't agreed is sent to `/code-of-conduct`
from every page, however they signed in. The page shows the words, the date
they were last revised, an "I agree" button and "Sign out instead", without the
app's navigation. Agreeing records the time on the person's account and takes
them to their usual home.

The words stay readable at the same address afterwards, and the page footer
links to it. Visitors who aren't signed in can read it too, so
someone can see what they would be agreeing to before they sign up.

- **Make the words yours before you turn it on.** They live in
  `config/locales/en/code_of_conduct.en.yml`. The default is short and general,
  and it tells people to report to "the people who run" the app without saying
  how to reach them: add that. The app's name and the word for a workspace are
  filled in for you.
- **Change `revised_on` when you change the words.** It is the date at the top
  of the same file. Everyone who agreed before that date is asked again the
  next time they open a page.
- **A revision counts by the day.** Someone who agrees earlier on the day you
  revise the words is not asked again. Deploy a revision before people start
  their day, or date it for tomorrow.
- **The app refuses to boot with the setting on and a `revised_on` that is
  missing, blank or not a date.** The message names the key.
- **Only four things stay reachable before someone agrees:** the page itself,
  signing out, confirming an email address, and asking for a fresh confirmation
  email. A form submission is redirected to the page without being acted on,
  and a request that isn't for a page gets 403.
- **It runs ahead of onboarding.** Under the `none` preset a new person agrees
  first and then starts the [onboarding wizard](/docs/developer/onboarding).
- **One timestamp, no history.** The app keeps `users.code_of_conduct_accepted_at`
  and nothing else: no record of which wording someone agreed to, and no
  operator page listing who has agreed.
- **People who aren't signed in are never asked.** Public pages stay open to
  visitors, and the code of conduct is one of them: a visitor sees the words
  without the buttons.

## For forks

See [Forking this template](/docs/developer/forking) for the full forking guide and [Presets](/docs/developer/presets) for the four tenancy presets.

`WORKSPACE_ON_SIGNUP` controls which workspace, if any, a new user lands in at registration:

- `personal` — auto-create and land in "your workspace" (the default solo posture)
- `shared` — land every new user in a single shared workspace (single-tenant SaaS)
- `none` — no workspace at signup; the user is redirected to create or join one

This env var pairs with `SIGNUP_MODE` (`open` or `invite_only`, the default) to define the full onboarding posture. The model above is the same in all three cases — only the initial landing changes.
