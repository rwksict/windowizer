# Windowizer

A SketchUp extension that makes storefront windows from selected faces.

## Install

Copy these into your SketchUp `Plugins` folder:

```
smustard_windowizer.rb
smustard_windowizer/
```

Then restart SketchUp. Windowizer appears under **Extensions** (or **Plugins**) and in the right-click menu when a face is selected, and can be turned on or off in **Extension Manager**.

### Upgrading from Windowizer 4.0

Delete these old files from `Plugins` first:

```
windowizer4.rb
windowizer4stylemanager.rb
windowizer4-en-US.html
windowizer4languages/
offset.rb
arraysum.rb
array_to.rb
getMaterials.rb
```

(Keep `offset.rb`, `arraysum.rb`, `array_to.rb` or `getMaterials.rb` only if another plugin of yours still needs them.)

Styles saved in your models still load.
