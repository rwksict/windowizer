# W4.8 Test: outline-change spike

`w48_outline_test.rb` is a standalone proof of concept for Windowizer 4.8,
not part of the extension. It answers one question: when the edges around a
window's opening move, can we notice and refit the window's group reliably,
and what does undo look like afterwards?

## Install

Copy `w48_outline_test.rb` into SketchUp's Plugins folder and restart, or
load it from the Ruby Console:

    load "C:/path/to/w48_outline_test.rb"

Loading it again replaces the old observers, so you can edit and reload.
Needs SketchUp 2020 or newer. Keep the Ruby Console open.

## Use

Right-click one or more faces > **W4.8 Test**. Each face is erased and
replaced by a group holding a 4" inset (back face plus reveal sides); the
perimeter edges stay in the wall. Then move, split or redraw those edges.

Extensions > W4.8 Test has: Check now, Report, which detector to use
(both / edge observers / commit check), 4" or 6" inset for new setups,
whether the refit joins the user's undo step, whether to erase faces
SketchUp puts in the opening, and verbose logging. The same settings are
on the console: `W48Test.mode = :edges`, `W48Test.inset = 6`,
`W48Test.merge_undo = false`, `W48Test.report`, `W48Test.check_now`.

## Test checklist

Run each with mode **both** first, then repeat the interesting ones with
**edges** and with **model**, noting which detector fired and how often.

### Set up

1. Opening inside a wall face (fully bounded), like the snip.
2. Opening at the bottom corner of a wall (partially bounded).
3. A whole wall face of a box (edges shared with faces at an angle).
4. A loose face with no neighbours (unbounded).
5. Two adjacent faces selected together, sharing an edge.
6. A non-rectangular face (L-shape or sloped head).

### Change the outline

7. Move one edge of the opening within the wall plane.
8. Move one corner (vertex) of the opening.
9. Stretch the whole wall with Scale or Move so the opening edges move.
10. Draw a line from an opening edge to a wall edge (splits the edge; the
    log should say "edge picked up" and relink without a rebuild).
11. Draw a line across the opening (SketchUp fills it; look for "SketchUp
    filled the opening" and whether the refit follows the smaller piece).
12. Erase one opening edge, then redraw it.
13. Move an opening edge out of the wall plane (should log FAILED: not in
    one plane, and leave the group alone).
14. Move the wall and the group together (should log "unchanged").
15. Move only the group (it should snap back to the opening).

### Undo

16. After step 7, Undo once. With merge on, the edge and the group should
    both go back in one step and the log should say "unchanged".
17. Redo, then Undo again. Check that Redo still works.
18. Turn merge off and repeat 16: the first Undo should take back only the
    refit and the log should report a MISMATCH without rebuilding.
19. Undo the W4.8 Test setup itself, then Redo it.

### Persistence

20. Save, close and reopen the model; Report should list the windows, and
    moving an edge should still refit.

For each case, note: what fired (edges / model / undo lines), whether the
group matched, any FAILED line, and anything SketchUp did that the log
didn't explain.
