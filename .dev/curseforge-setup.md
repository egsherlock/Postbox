# Listing metadata

The values Postbox is published under, as a record. CurseForge is already set up
with these — the reason to keep the file is that the same answers are needed again
for Wago, WoWInterface, or any future listing, and they should not be re-invented
slightly differently each time.

For the release process — what to update when, and how to write the changelog — see
[RELEASING.md](RELEASING.md). For the description body, see
[curseforge-listing.md](curseforge-listing.md): that file is the paste, and nothing
but the paste.

| | |
|---|---|
| Name | **Postbox — Modern Mailbox & Mail Manager** |
| Slug | `postboxmail` (NOT `postbox`: that is another author's addon, project 1680332) |
| Category | **Mail** (secondaries: Map & Minimap, Auction & Economy) |
| License | **Custom**, from 2.1.0: the PolyForm Noncommercial License 1.0.0 with the maintainer's four notes. Paste the first 28 lines of `LICENSE` (its opening and the four notes) into the Custom box. 2.0.0 and earlier stay GPL v3. Set by hand in the project's settings; nothing uploads it. |
| Game versions | Retail **12.0.7** and **12.1.x**, and **WoW Forever 1.60.x** (from 1.60.0) — no Classic flavours. Nothing to switch on: the packager tags each file for every number in `Postbox.toc`'s `## Interface:` line (16xxx is Forever), so one file is listed under both |
| Tags | `mail`, `mailbox`, `inbox`, `auction house`, `ui replacement`, `quality of life`, `minimap`, `elvui` |
| CurseForge project id | `1639171` (also in `Postbox.toc`) |
| Automatic packaging | **Off.** The GitHub Action builds and uploads; two packagers means two competing files per tag. |

## Summary

Kept identical to `## Notes` in `Postbox.toc`, so the pitch reads the same in the
in-game AddOns list, on CurseForge and on Wago. 239 of the 250 characters allowed:

> A modern mailbox replacement: clear a full inbox in one click or just the mail you
> choose, complete any recipient as you type, right-click to attach, and see what is
> waiting without visiting a mailbox. Wears your ElvUI or EllesmereUI look.

Says what it is before what it does, so "mailbox" lands early for search. Then four
things a player would actually notice, and **both UI packs by name** — people search
for what fits their setup, and ElvUI goes first because far more people run it.

**"Or just the mail you choose", not "sweeps your auction mail".** An earlier draft
said the latter and it was an overstatement: the sweeps filter by KIND — expired,
sold, bought, cancelled, other — which is mostly auction mail but is not limited to
it, and "All mail" is a sweep too. Claiming a narrower feature than the one that
exists is a strange way to lose people.

The minimap icon and the memory are both left out for space. The icon is the most
visible thing in the screenshots so the listing sells it regardless; the memory is
covered by "see what is waiting without visiting a mailbox", which describes the
benefit without spending words naming the mechanism.

**If the summary changes, it changes in three places:** here, `Postbox.toc`, and the
CurseForge/Wago listing fields.

## Images

The description body uses absolute `raw.githubusercontent.com` URLs pointing at this
repository on `main`. That is what lets the same markdown work on CurseForge, on Wago
and on GitHub — a relative path resolves on GitHub and nowhere else.

They depend on the repository staying **public**. If it ever goes private the listing
images break everywhere at once; CurseForge's own media manager is the fallback.

## Gallery (2026-10-17)

The gallery is `docs/gallery/`, numbered in upload order (01 is the Featured cover,
"Your mailbox, your way."). Everything is 16:9: the slideshow over the description is a
fixed 834 x 472 and letterboxes anything else; the pop-up viewer is at most 1200 wide.
Slides are 1200 x 679, the cover 1774 x 1004. Sources: `.dev/design/media-src/clips`
(`src/gallery.jsx`, `src/entries/gallery.jsx`, `gallery-render.sh`) and the cover from
`stills/src/hero-gallery.html`. The description itself is HTML in
`docs/curseforge-listing.md` (pasted into the Markdown editor), images from `main`.
