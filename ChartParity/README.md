# Chart parity fixtures

A Chart's description is parsed and laid out by three ports of one design: the Swift code in `ActionUI/Core/Helpers/Chart` and `ActionUIRendererShared/Sources/Chart` (used by the Linux and Windows renderers), its Kotlin port in the Android library, and its JavaScript port in the web renderer. These fixtures keep them in step: the Swift layout's output is recorded once, and the ports are tested against the recording.

- `fixtures/` - one chart per file: `{"width", "height", "chart", "scroll", "selection", "defaults"}`. `chart` is a Chart element's `chart` description, with its rows inline in `data`. `width` and `height` are the chart's size in points. `scroll` (optional) is where the scrolling axes' windows start, `{"x", "y"}` in axis units, as a user's scrolling leaves them. `selection` (optional) is the element's value, the selection as a JSON string. `defaults` (optional) is `"iOS"` for the defaults Swift Charts draws with on iOS (`ChartLayoutDefaults.iOS`), which Android and the web on a phone use; without it the layout takes the macOS defaults. The files named `demo-*` are the charts of the test app's `Chart*.json` documents; the files named `refuse-*` are descriptions that are refused in part or whole.
- `expected/` - for each fixture, what the Swift code makes of it:
  - `cleaned`: the description as the element stores it, with what it refused taken out;
  - `warnings`: the warnings logged while parsing it, word for word, sorted (Swift visits an object's keys in no fixed order, so the order they were logged in can change from run to run);
  - `geometry`: where the plot is, the axes' scales, the scroll windows and the annotations' frames;
  - `primitives`: the drawing primitives, one per line, in drawing order.

A date that is a number in a fixture or an expected file (a scroll position, a date axis's domain or scroll window) is seconds since 2001-01-01 00:00:00 GMT, the reference date Swift's Date counts from, which the layout uses for dates as numbers.

Each primitive is an object with a `kind` (`line`, `rect`, `bar`, `symbol`, `path`, `markedLine`, `fill`, `text`, `turnedText`, `beginEffect`, `endEffect`, `beginPlot`, `endPlot`, `roundedFill`, `border`, `gradientBar`) and its fields. Points are `[x, y]` and rectangles `[x, y, width, height]`, in points from the chart's top leading corner. A path is a list of `["M", point]`, `["L", point]`, `["C", control, control, end]` and `["Z"]`. An ink is `{"color": color}`, `{"text": opacity}` (the theme's text color) or `{"blend": [colors], "at": fraction}`. A color is `{"named": name}`, `{"rgba": [r, g, b, a]}` or `{"base": color, "opacity": fraction}`. Every number in `geometry` and `primitives` is rounded to 6 decimals when its size is under 1e15 (written as it is past that), -0 is written 0, and one that is not finite is the string `"nan"`, `"inf"` or `"-inf"`. A field that is optional (a shadow's `color`, an annotation's `center`) is left out when absent; a scroll window that is absent is `null`. `cleaned` keeps the description's numbers as they are.

Orders the field names do not show: a bar's `corners` are `[topLeading, topTrailing, bottomTrailing, bottomLeading]`; an axis scale's `bands` are its categories in their order along the axis; its `transform` is `"linear"`, `"log"`, `"squareRoot"`, `{"power": exponent}` or `{"symmetricLog": constant}`; its `kind` is `none`, `bands`, `numbers` or `dates`, the last two with `domain: [lo, hi]`.

## Fixed text metrics

The layout measures and formats text through the renderer. To keep fonts and locales out of the corpus, both ports lay the fixtures out with these metrics instead:

- **Size:** every Unicode scalar (code point) is 6 points wide, and a line of text is 13 points tall.
- **Numbers** with `d` decimals (`d` held to 0 through 6): the number's size times 10 to the `d` (computed in double arithmetic, as 1.0 times 10 `d` times), rounded half away from zero to a whole number, then written with no grouping, "." before the last `d` digits (with zeros in front to have a digit before the "."), and "-" before a negative number whose whole number is not 0. The multiplication is not exact, so 1.005 with 2 decimals is `1.00` (1.005 times 100 is 100.49999999999999), not the `1.01` a decimal rounding of the text "1.005" gives. A number that is not finite, whose size is 1e15 or more, or whose whole number is 1e18 or more is written `big`.
- **Number formats:** `integer` is 0 decimals; `decimal` is its maximum fraction length, else its minimum, else 2 decimals; `percent` is the number times 100 with its maximum, else minimum, else 0 decimals, then `%`; `currency` is its code, a space, and the number with its maximum, else minimum, else 2 decimals.
- **Dates:** the date rounded down to a whole second, in GMT on Foundation's Gregorian calendar (Julian before 1582-10-15, as `java.util.GregorianCalendar`, not `java.time`'s proleptic calendar), as `yyyy-MM-dd HH:mm:ss` (the year of its era, padded to 4 digits and not cut), then `|` and the date format skeleton the layout asked for (`2026-12-03 14:00:00|j`).
- **Time zone and calendar:** the user's time zone is GMT and the week starts on Sunday, for dates in the rows, for bins and for ticks.

## Who checks them

- Swift: `ActionUIRendererShared/Tests/Chart/ChartParityTests.swift`, in the portable test target that the Linux and Windows builds run. It lays out each fixture and compares it with `expected/`.
- Android: `ActionUIAndroid/library/src/test/java/com/abracode/actionui/Helpers/Chart/ChartParityTest.kt`, a JVM unit test (`./gradlew :library:testDebugUnitTest`), with the same comparison.
- Web: `ActionUIWeb/test/chart-parity.test.mjs` (`node --test test/chart-parity.test.mjs` in `ActionUIWeb`), with the same comparison.

Numbers may differ by up to 0.001 points: the math libraries of Swift, the JVM and JavaScript can differ in the last bit of a sine or a power. Everything else (texts, kinds, the order of primitives, warnings) must match exactly.

## Recording

A change to the Swift parsing or layout that changes a chart re-records `expected/`. Run the Swift test with the variable set:

```
ACTIONUI_CHART_RECORD=1 swift test --filter ChartParityTests
```

Look at the diff before committing it: a recording is only as right as the code that made it. Until the Kotlin and JavaScript ports have the same change, their tests fail on the fixtures the change touched, which is the point: the failure names the fixture and the first differences.

Add a fixture when a change adds or fixes a behavior that no fixture covers, record, and port.
