# ADR-0002 — Own control bar over the embed, behind a PlayerBackend protocol

Date: 2026-12-15
Status: accepted

## Context

ADR-0001 kept YouTube's own controls. The owner wants a bare player with the app's own controls. The owner also wants to try two more ways of playing (a native player and a music mode) side by side before choosing one, so players must be swappable and removable.

## Decision

The embed runs with `controls: 0`, `fs: 0` and `disablekb: 1`. The app draws one control bar (play/pause, seek, time, volume and mute, full screen) and handles keys and window dragging itself.

Every way of playing implements one small `PlayerBackend` protocol: state, view, load, play, pause, seek, volume, mute and teardown. The session, the controls and the input handling are shared. `PlayerKind` and its factory are the only place that names a concrete backend, so removing a backend means deleting its files, its case and its factory arm.

This amends the first consequence of ADR-0001: YouTube's control bar no longer stays. Its branding, overlays and ads do.

## Consequences

- YouTube's Required Minimum Functionality says nothing may be drawn in front of an embedded player, including its controls. Our bar overlaps the bottom of the player while it is visible. The owner accepted this for a personal tool.
- YouTube's full-screen button and keyboard shortcuts are replaced by ours.
- The bar hides after a short time without pointer movement, so clicks reach the page (an ad's Skip button, a consent dialog).
- The embed's state is polled through the IFrame API: time and duration four times a second, about once a second when the page is hidden.
- Each backend must honour the quiet smoke mode.
- Native playback through stream extraction is a separate decision, to be recorded in a later ADR.

**Amended (2026-12-17).** The sentence that YouTube's overlays stay no longer holds for the bottom row and the title bar: see ADR-0010.

**Amended (2026-12-23).** While a video restored after a quit ([ADR-0014](0014-come-back-to-the-video-on-screen-paused.md)) has not yet played and play is not asked for, a plain click on it goes to the app, which plays it, and never reaches the page. Every other click reaches the embed's page as before.
