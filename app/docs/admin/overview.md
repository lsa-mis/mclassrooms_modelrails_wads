---
title: Administrator Guide
description: Curating the classroom directory — roles, room editing, visibility, notes, and the admin console
keywords: admin administrator editor curation hide unhide bulk upload announcements editor assignments characteristic display rules unit display names sync scope reference data
---

# Administrator Guide

MClassrooms is a **curated directory**: automated syncs keep the underlying room
data fresh, and **administrators** and **unit editors** layer curated content —
photos, descriptions, notes, and visibility decisions — on top. This guide covers
those tools. For how roles look from a user's perspective, see
[Roles & Access](/docs/user/workspaces).

## Who can do what

- **Admins** (directory administrators) can do everything, across every unit.
- **Editors** are scoped to one or more **units** (department groups). They can
  edit the rooms in their assigned units — but not rooms outside them, and not
  the admin-only actions below.
- **Viewers** — everyone else — browse the directory but change nothing.

Access is derived from your U-M identity on every request; there's nothing to set
up per session.

## Curating a room

A room's page looks the same to you as it does to everyone else: no note
composer, no hide button, no curation controls. The one difference is an
**Edit room** button.

**Edit room** keeps you on the same page and layout and adds the editing
controls in place:

- **Room details** sit under the photos: the nickname and the ADA seat count.
  The total seat count, room features and contacts sync nightly from U-M
  Facilities, so they're shown but not editable.
- **Listed in Find a Room** is a switch in the bar at the top, next to
  **Cancel** and **Save changes**. The bar stays in view while you scroll.
- **Notes** gain the composer and their Edit, Delete and Reply controls.

**Save changes** applies the nickname, the ADA count and the listing switch
together. Notes post on their own, and media saves from its own dialog.

What you can change depends on your role:

| Capability | Editor (own units) | Admin |
|------------|:------------------:|:-----:|
| Nickname and ADA seat count | yes | yes |
| Notes & alerts | yes | yes |
| Hide a room (one-way) | yes | yes |
| Unhide a room | — | yes |
| Photos, 360° panorama, seating chart, gallery | — | yes |
| Edit rooms in any unit | — | yes |

Every curated change is written to an **audit trail** with a before/after record
of exactly what changed.

### Adding media

In edit mode, a **Photos & 360° panorama** strip sits on top of the photos.
It says what the room has (say, a panorama and four photos) and holds
**Edit panorama** (or **Add panorama**) and **Manage photos** (or **Add
photos**). The seating chart is edited from its thumbnail in the **Plans &
documents** card.

Each opens a wide dialog shaped like the profile-photo editor: a large
preview beside the alt text and description, so you can describe the image
while looking at it. Click the preview, or **Upload new**, to choose a
replacement; **Save & apply** saves it with any text changes. **Remove
panorama**, **Remove seating chart** and **Remove photo** ask you to confirm
and apply straight away, then bring you back to that dialog with a note of
what was removed. Choosing a new file shows it in the preview before you
save. **Manage photos** lists every photo the same way, each with its
position.
Editors see the same strip with a note that media is managed by
administrators, and flag problems with a note instead.

Attachments are capped at 10 MB; images are PNG / JPEG / WebP / HEIC, and
PDFs are allowed only for seating charts and floor plans. For batches, use
**Bulk uploads** below.

### Clickable floor plans

A floor plan image can link each classroom to its room page. Open a room's
**floor plan** page and choose **Edit clickable shapes** (admins only; the floor
needs an image plan, not a PDF).

- **Draw a shape.** Click the corners of a room on the plan, then select
  **Finish shape** (or press Enter, or click the first corner again) to close it. **Two-click rectangle** draws
  a plain rectangle from opposite corners. **Start over** (or Esc) clears the
  shape you are drawing.
- **Trace shapes from the plan.** **Trace shapes from the plan** finds the
  classrooms on the plan and adds a shape for each classroom that has none,
  marked **Needs review**. It never changes a shape that already exists. It
  works on plans where the classrooms share one fill colour with the room
  number printed inside; on other plans it says nothing could be traced, and
  you draw the shapes by hand. Always look over what it adds before showing it
  to visitors.
- **Save it for a room.** Choose the room under **Add a shape** and select
  **Save shape**. Visitors can click that area of the plan to open the room.
  The page updates in place, so a half-drawn shape is not lost when you save
  or confirm another room.
- **Read the plan and the room cards together.** Every classroom on the floor
  has a card beside the plan with its status: **Shown to visitors**, **Needs
  review**, **Plan changed**, or **No shape yet**. On the plan, shapes shown to
  visitors are solid green and shapes that are not are dashed amber. Point at a
  shape to highlight its card, or at a card to highlight its shape.
- **Adjust.** Drag a corner, or focus it and use the arrow keys (hold Shift
  for bigger steps). Delete removes a focused corner. **Reshape** on a card
  loads an existing shape for the same adjustments.
- **Review.** Shapes marked **Needs review** are hidden from visitors until
  you select **Show to visitors** on their card. Once you have looked them over,
  **Show all** at the top of the list shows every one of them at once. It leaves
  shapes marked **Plan changed** alone, because those need a look first.
- **If the plan image is replaced**, the shapes stay but are marked **Plan
  changed** with a warning, and visitors stop seeing them. Check that they
  still line up, then **Confirm as is** or reshape them.

A hidden room's shape is not shown on the plan.

## Visibility (hide / unhide)

Rooms and buildings can be hidden from the public directory. For a room, use
the **Listed in Find a Room** switch in edit mode and **Save changes**:

- **Hiding is one-way for editors.** An editor can hide a room in their unit (say,
  one that's out of service), but only an **admin** can bring it back — a hidden
  room can't be quietly un-hidden. Saving asks the editor to confirm, and the
  room then leaves their view entirely.
- **Admins hide and unhide** both rooms and buildings. A hidden room shows
  admins a hatched **Hidden · not listed in Find a Room** overlay across its
  photos.
- **Seeing hidden inventory.** Admins get **Listed / Hidden rooms / Hidden
  buildings** views (beside the sort control on Find a Room, and a "show hidden"
  toggle on the buildings index), with a banner whenever you're viewing hidden
  inventory. Non-admins never see hidden rooms or buildings anywhere — including
  by direct link.

## Notes & alerts

Admins and editors can attach **notes** to a room or building. Mark a note as an
**alert** to surface it prominently — a highlighted badge on result cards and the
room page. Notes support one level of replies, and like every curated change they
are audited.

## The admin console

The admin console (`/admin/…`) has six screens:

| Screen | What it's for |
|--------|---------------|
| **Announcements** | Post a banner in one of three slots — the home page, Find a Room, or the About page. One announcement per slot. |
| **Bulk uploads** | Drop a batch of room photos / panoramas / seating charts; MClassrooms matches each file to a room by its facility-code filename, shows matched vs. unmatched, and you commit the matched set. |
| **Editor assignments** | Grant or revoke a user's **editor** access, scoped to a specific unit. This is how you make someone an editor. |
| **Characteristic display rules** | Control how room characteristics appear — which show up as **filters** on Find a Room versus room-page information only, their grouping, and icons. |
| **Unit display names** | Override a raw department-group name with a friendlier display name. |
| **Sync scope rules** | Scope which campuses and buildings the nightly data sync includes or excludes. |

## Data sync

Room, building, characteristic, and contact data comes from U-M systems via an
automated **nightly sync** — you don't enter it by hand. Curated content (photos,
notes, display-name overrides, visibility) is layered on top and is **preserved
across syncs**. Use **Sync scope rules** to control which campuses and buildings
the sync covers.

---

**Related:** [Roles & Access](/docs/user/workspaces) · [Finding a Room](/docs/user/finding-a-room) · [Rooms directory (developer)](/docs/developer/rooms-directory)
