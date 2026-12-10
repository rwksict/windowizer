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
