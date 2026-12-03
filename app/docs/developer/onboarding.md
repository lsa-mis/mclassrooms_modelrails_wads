---
title: Onboarding Journey
description: How first-run onboarding works under the none posture — step flow, state model, email-verification gate, and fork seams.
keywords: onboarding first-run wizard workspace none posture WORKSPACE_ON_SIGNUP onboarded_at email verification
---

# Onboarding Journey

The onboarding wizard is active only when `WORKSPACE_ON_SIGNUP=none`. In every other posture (`personal`, `shared`) the wizard is inert — all guard logic returns early before any redirect fires. See [Workspace-optional (none)](/docs/developer/presets-none) for the broader none-posture setup.

> See this journey drawn as a wireframe in [Application Flows](/docs/developer/application-flows).

## When it triggers

`RequiresOnboarding` (`app/controllers/concerns/requires_onboarding.rb`) installs a `before_action` in `ApplicationController`. The guard redirects to `onboarding_path` only when **all three** conditions hold:

1. `TenancyConfig.none?` — the app is running under `WORKSPACE_ON_SIGNUP=none`.
2. `Current.user && !Current.user.onboarded?` — a signed-in user who has not yet completed setup.
3. `request.format.html?` — a page navigation, not a background XHR or JSON request.

When `CODE_OF_CONDUCT` is on, its gate is declared ahead of this one: someone who has done neither agrees to the [code of conduct](/docs/developer/users-and-workspaces#code-of-conduct) first, then starts the wizard.

Controllers that must stay reachable mid-wizard (the wizard itself, sign-out, email verification/resend, re-authentication, the client area and the operations area) call `skip_onboarding_requirement`.

## State model

Only one column is persisted: `users.onboarded_at`. Everything else is derived on demand.

- `User#onboarded?` — `onboarded_at.present?`
- `User#onboarding_workspace` — `workspaces.kept.first` (the first kept workspace owned by the user)
- `User#onboarding_step` — the base template ships a single step, so this always returns `:workspace`. A fork adding more steps re-derives this from whatever domain state it introduces (see Fork seams below).

`onboarded_at` is stamped as soon as `Onboarding::WorkspacesController#create` saves the workspace — the base template's wizard has no further step to wait on. `OnboardingsController#update` (the "skip/finish" action) also stamps it, for a fork that adds steps after workspace creation.

## Step flow

`OnboardingsController#show` is the single entry point. It reads `User#onboarding_step` and dispatches:

| Step | Controller | What happens |
|------|-----------|--------------|
| `:workspace` | `Onboarding::WorkspacesController` (`new`/`create`) | Name the workspace, then land on it |

`OnboardingsController#update` (PATCH `/onboarding`) provides a "skip for now" / finish path for a fork that adds steps after workspace creation.

### Base controller

All step controllers inherit from `Onboarding::BaseController`, which:

- Calls `skip_onboarding_requirement` (so the wizard is not caught by its own guard).
- Uses `layout "onboarding"`.
- Runs `require_not_onboarded` — redirects already-finished users to `root_path`.
- Runs `set_onboarding_workspace` — resolves `Current.workspace` from `User#onboarding_workspace`; `nil` at the workspace step.
- Rescues `Pundit::NotAuthorizedError` with `leave_onboarding` — stamps `onboarded_at` and sends the user to their workspace (or home, before one exists), since a step their role can't take means the wizard no longer applies.

`Onboarding::BaseController` does **not** include `WorkspaceScoped` — workspace context is set manually via `set_onboarding_workspace`.

## Routes

```ruby
resource :onboarding, only: %i[show update]

namespace :onboarding do
  resource :workspace, only: %i[new create]
end
```

## Soft email-verification gate

Email verification runs in parallel with onboarding — it is non-blocking.

- Magic-link signup (`MagicLinkCallbacksController#create`) marks the email as verified immediately (the link itself proves ownership). The email-verification gate is only relevant when an account's email sign-in is still unverified — the one created when an account that signed up with Google or GitHub sets a password. `EmailVerificationsController#new` renders a Resend button (`email_verification_resend` route).
- A reminder banner (`app/views/shared/_email_verification_banner.html.erb`) appears in the authenticated layout whenever `Current.user.email_verification_pending?` is true.
- `EmailVerificationsController#show` (token link) renders a confirmation without changing anything; its button POSTs to `#create`, which verifies the address and lands on `after_authentication_url`.

The wizard proceeds regardless of verification status — users can complete onboarding before verifying their email.

## Fork seams

To customize onboarding in a fork:

- **Different/more steps** — add step controllers inheriting from `Onboarding::BaseController`; add routes under `namespace :onboarding`; update `Onboarding::WorkspacesController#create` to redirect into your first added step instead of stamping `onboarded_at` directly.
- **Different state** — override `User#onboarding_step` to return your custom symbols; add a corresponding `when` branch in `OnboardingsController#show`.
- **Skip onboarding entirely** — override `User#onboarded?` to always return `true`, or remove the `RequiresOnboarding` include from `ApplicationController`.
- **Different landing** — override `authenticated_home_path` in `Authenticatable` (see [Workspace-optional (none)](/docs/developer/presets-none)).
