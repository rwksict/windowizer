# Windowizer ideas and issues

Logged items that aren't built yet. The full design notes are in the
"Windowizer 4.4–4.7 and 5 design" doc.

## 4.6

### Select the new windows and switch to Edit after creating them

Related to multi-edit and the New/Edit scope switch.

- **Issue (Dec 10, Rick):** after creating a window, you have to switch to
  the Edit tab by hand to change it. Changing values and pressing Apply on
  the New tab asks you to select a face first.
- **Proposal:** after Apply on the New tab, select the windows it built and
  switch the dialog to Edit, so the next Apply tunes them.
- Selecting a new face clears that selection and goes back to New, keeping
  the last settings.
- A freshly created window's style starts unlocked, so tuning it doesn't
  ask about changing the style (ties in with the style lock idea).
- With several faces windowized at once, this needs multi-edit (Edit is
  disabled for several windows today), so it may wait for that work.

### Run level and pattern horizontals all the way to the head (for discussion)

- **Today (4.5.5–4.5.6):** under a sloping head, a level `<max` or `[ ]`
  pattern line that would leave under 6" of glass below the head stops at
  the vertical mullion, so no sliver is made.
- **Idea (Dec 10, Rick):** an option to keep those lines running to the
  top frame and keep the pattern unbroken, even where that leaves slivers.
  Some designers would fill the slivers with metal spandrel panels.
- To discuss: a per-window setting or a style setting, whether the sliver
  panes get their own material (spandrel) instead of glass, and whether the
  same option applies to the last pane of a plain `[ ]` pattern on a level
  head (which merges a sliver into the pane before today).

## Later

### Occasional horizontal glass mullions (butt glazing)

- **Today (4.7):** with Butt glazed, a mullion height of 0 draws no
  horizontal mullions, so every row meets at a silicone joint with nothing
  behind it; a frame material like GlassColor makes the verticals read as
  glass mullions (fins).
- **Idea (Dec 10, Rick):** a horizontal glass mullion at some joints but
  not every one. Needs a way to say which row joints get a mullion (for
  example a per-joint mark in the Vertical panes field).

### Level joints all the way across in glass fin walls (preview follow-up)

- **Today (4.7 preview):** with Butt glazed and a mullion height of 0,
  a level joint under a sloping head either runs to the head and then
  slopes up to meet the side (Run lines to the head on), or stops well
  short at the 6" sliver limit (off).
- **Idea (Dec 10, Rick):** when the mullion height is 0, drop the sliver
  limit so a level joint stops only where staying level would actually hit
  the head, whatever the checkbox says (or grey out Run lines to the head
  then).
