# Model Forecast Window

Status: **Approved**
Date: 2026-12-07
Approved: 2026-12-07

## 1. Problem

The Forecast tab shows a site-by-day summary. The site page shows a time-by-day
forecast. Today a model comparison opens below the site page's 7-day table. The
pilot must open the site page first and then find the comparison. The two steps
are indirect, and the comparison is not one clear view.

## 2. Goal

Give one screen that answers "what does each weather model say for this site,
this day, and this hour?"

A tap on a forecast cell opens that screen. The wind rose, the description and
the model table always show the same selected hour and model.

## 3. Entry points

1. **Forecast tab, site-by-day cell.** Open the window directly. Do not open the
   site page.
2. **Site page, time-by-day cell.** Open the window with that day and hour
   selected.
3. **Site page, date header.** Open the window with that day and no cell
   selected.

A site name still opens the site page.

## 4. Window layout

The window is a full-screen page.

**Header**

- Title: the site name.
- Subtitle: the day, such as `Friday, 12 December`.

**Body, from top to bottom**

1. Sub-heading: `Now · current forecast`, or `13:00 · GFS`.
2. Condition row: wind rose on the left, flyability label and description on
   the right.
3. Model chips.
4. Time-by-model table with 13 rows, 07:00 to 19:00.

```
+--------------------------------------------------+
| <  Mount Bakewell                                |
|    Friday, 12 December                           |
+--------------------------------------------------+
| 13:00 · GFS                                      |
|                                                  |
|   (wind rose)   Unsafe                           |
|                 GFS: 4.1 km/h from NNE (15°) -   |
|                 wrong direction (needs: E)       |
|                                                  |
| [Auto] [GFS] [ICON] [ECMWF] [MF] [JMA] [GEM]     |
|                                                  |
| Time | GFS | ECMWF | ICON | ...                  |
| 7h   |     |       |      |                      |
| ...  |     |       |      |                      |
+--------------------------------------------------+
```

## 5. Behaviour

- On open, no cell is selected. The rose shows the current forecast. The
  sub-heading reads `Now · current forecast`.
- A tap on a table cell selects that model and hour. The sub-heading, rose,
  description, column tint and cell outline change together.
- A second tap on the same cell clears the selection and returns to `Now`.
- If the current forecast is null, the rose shows only the launchable sectors.
  The description says `Tap a cell to see its conditions.`
- If the selected cell has no data, the description says `No data for this
  hour.`
- A chip adds or removes a model column. At least one model stays selected.
  If the active model is removed, the selection clears and the window returns
  to `Now`.
- The chip selection is the same saved model preference the rest of the app
  uses.

## 6. Condition description

The sentence is `FlyabilityHelper.getTooltipForLevel` for the selected wind
data and the site's launchable directions.

- When a cell is selected, prefix the model abbreviation:
  `GFS: 4.1 km/h from NNE (15°) - wrong direction (needs: E)`.
- The label above the sentence is `FlyabilityHelper.getLabelForLevel`:
  `Safe`, `Caution`, `Unsafe` or `Unknown`.

## 7. Tables

### 7.1 Forecast tab site-by-day table

- The cell shows the daily summary dot.
- A tap opens the model forecast window for that site and day.
- The cell has no hover card.

### 7.2 Site page time-by-day table

- A tap on a filled cell opens the model forecast window with that cell's hour
  selected.
- A tap on a date header opens the window with no hour selected.
- The table has no hover card.

### 7.3 Time-by-model table

- One row per hour, 07:00 to 19:00.
- One column per selected model.
- The selected model column is tinted.
- The selected cell has a 2 px primary-colour outline.
- The outline is painted over the cell, so the row height does not change.

## 8. Hover

Remove the hover card from every flyability cell in these tables:

- Forecast tab site-by-day table
- Site page time-by-day table
- Model window time-by-model table

The card covered the cells and interfered with taps. Keep the reading in a
`Semantics` label, so screen readers keep it.

Site-name tooltips and model chip and header tooltips stay.

## 9. Data

- **Site:** `ParaglidingSite`, including `windDirections`.
- **Models:** `WeatherService.getAllModelForecasts(latitude, longitude)`.
- **Current forecast:** `WeatherService.getWindData(latitude, longitude, now)`.
- **Model preference:** `PreferencesHelper.getComparisonModels` and
  `PreferencesHelper.setComparisonModels`.
- **Flyability:** `FlyabilityHelper` with the saved maximum and caution wind
  speeds.
- **Hours:** `FlyabilityConstants.startHour` to `endHour` inclusive.
- **Day:** the concrete tapped date. Do not recompute `now + dayIndex` when the
  window builds.

## 10. Acceptance criteria

1. A Forecast tab cell opens the window. The site page does not open.
2. A site page cell opens the window with its hour selected.
3. A site page date header opens the window on `Now`.
4. The window shows the site, day, sub-heading, rose, description, chips and
   table.
5. A cell tap changes the sub-heading, rose, description, column tint and cell
   outline.
6. A second tap on the same cell returns to `Now`.
7. A chip removes its model column. The last selected model cannot be removed.
   Removing the active model clears the selection.
8. No flyability cell shows a hover card. Screen readers still read the
   condition sentence.
9. The inline comparison panel is gone, and no code refers to it.
10. When testing is allowed, `flutter analyze` is clean and the full test suite
    passes.

## 11. Non-goals

- Changes to the forecast data or to the weather model providers.
- Changes to the flyability thresholds or rules.
- A redesign of the site page header.
- A fix for the desktop window and OpenGL presentation issue.

## 12. Risks

- Loading all models can take time. Show a loading state. Keep the old table
  during a chip change, so the screen does not jump to a spinner.
- The current forecast can be null. The window must still open.
- A day outside the forecast range gives empty columns. Say so in the
  description.
- The shared model preference affects the comparison in the rest of the app.

## 13. Decisions already approved

- Full-screen page, not a dialog or sheet.
- Forecast summary cell opens the window directly.
- The window replaces the inline comparison panel on the site page.
- The description is the flyability sentence for the selected cell.
- No cell is selected on open. The rose uses the current forecast.
- The model chips stay.
- Header: site name, then day. Sub-heading: `13:00 · GFS`.
- Rose size: 96 px.
- The same cell tap clears the selection.
- Selected cell outline: 2 px primary colour.
