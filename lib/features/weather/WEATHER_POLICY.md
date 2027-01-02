# Route weather · 0.1-experimental

**Review required before production.** This is a relative exposure comparison for a route at standard CAI pace. It cannot determine whether a trail, a via ferrata or a glacier can be traversed, or whether someone has the right equipment or skills. The card labels the result as an ARET suggestion. The Why sheet explains its limitations and the need to assess conditions on site. it never uses words implying safety. Only development builds with `ARET_WEATHER_ADVICE=true` show it, and only `config/dev.json` sets it: production, and any build without a config file, shows forecasts, storm and rain lines, official alerts and the details, never a suggested window. Changing this requires a reviewed code change.

The decision code is in [hike_exposure.dart](hike_exposure.dart). Change the bands and allowances in [weather_policy.dart](weather_policy.dart), increment the policy version, update this document and run the scenario tests together. No new request, location upload or additional cache is involved.

## Evidence and timeline

1. Read the selected Italian civil day from the existing five-day response. Use UTC instants for chronology and elapsed time. Italian dates use the current EU last-Sunday March and October rules at 01:00 UTC. Display clocks in the device zone as explained under Sources and limits. Acquisition time never substitutes for departure. A forecast older than three hours, explicitly stale, missing a timestamp, future-dated, unavailable or simulated cannot support a suggestion.
2. Require a matching profile that returns to its start, unless the route is one way, and server duration consistent with the existing five-minute rounding. Reuse the walking timeline. Each consecutive pair contributes horizontal effort at 4 km/h and vertical effort at 300 m/h up or 500 m/h down. Ignore elevation noise below 3 m as in the walking model. DIN effort is the longer time plus half the shorter. Normalize cumulative effort to the server's duration. Retain each section's signed percent slope and overlapping mapped grade. Do not infer exposure, protection, snow cover or glacier travel from a grade. Unknown grades remain unknown.
3. Use every reported passage, the route-wide rain maxima and the first storm and likely-rain moments. Only located observations are associated with sections. The start belongs to the first section and other boundary observations to the section ending there. A section without observations has no measured attention level. The high point must agree with the DIN passage within two minutes, an experimental rounding allowance. A route maximum has no known time or position. The high point can fall between rain samples.
4. The backend checks rain roughly every 500 m. Its `covered` flag cannot establish continuous wind, temperature or visibility coverage. Today the other variables are supplied only at start, high point and finish. The experimental sampling requirement is at most 500 m between reported passages, no skipped forecast hour, and a located observation on each contiguous steep or technically graded run. This is a sampling rule, never proof of conditions between points. Ordinary long hikes fail it. Show **partial coverage** and withhold full-route advice. A limited comparison can still describe the sampled points under the rules below. A complete short hike can be compared at this resolution. Do not interpolate a cell across gaps or borrow the separate leaving-now response.
5. Check every future start. For a proposal, require more than five minutes of lead time and consecutive scenarios at t, t + 30 min and t + 60 min. The first two define the departure range. The last tests a further 30 min of stops after a delayed start. It shifts the whole hike using an actual forecast and bounds the return time. It does not simulate stopping at a particular location. With 31 starts (05:00 to 20:00) there are 29 windows; the last is 19:00, 19:30 and 20:00. Require at least two comparable windows. A missing interval, ambiguous duplicate start, missing critical value, incomplete return, Italian date rollover or forecast cutoff excludes every trio containing that defect. Unrelated trios retain their own coverage. Shared source, freshness, route and bulletin checks apply to every trio. Report the selected trio’s gaps and retain all rejected scenarios in the individual assessments. Times beyond the final supported start are never synthesized.
6. Estimate sunrise and sunset at the end of the route with the NOAA approximation. Compare absolute times, including the latest return. This ignores mountains, shadows, cloud attenuation and twilight. A start before sunrise or return at or after sunset excludes that scenario. Less than 45 minutes left raises attention.
7. For duration, intersect the walk with the union of hourly bins containing located observations of at least watch level. The API uses the hour ending at its timestamp. Count simultaneous factors only once. The result is minutes overlapping those hours, **not** minutes spent in actual adverse conditions. Route maxima without a timestamp add no invented minutes. Exact sectional exposure requires richer data.

## Evidence versus product decisions

- [Protezione Civile, thunderstorms and lightning](https://www.protezionecivile.gov.it/it/approfondimento/in-caso-di-temporali-e-fulmini/) describes mountain lightning hazards and avoiding high and exposed locations. ARET vetoes thunderstorms and every relevant yellow, orange or red alert. This is an app decision. The API already filters zones on or near the route. An unchecked bulletin is unknown. A verified empty list has no banner. The API supplies dates, not hours or bulletin age.
- [CAI, Commissione Centrale Escursionismo e Cicloescursionismo](https://www.cai.it/organizzazione/organi-tecnici-centrali/commissione-centrale-escursionismo-e-cicloescursionismo/) describes the T, E, EE, EEA and snow classifications. These describe technical context. CAI has not endorsed this policy, its grade combinations or its weather cutoffs.
- [US National Weather Service, wind chill](https://www.weather.gov/safety/cold-wind-chill-chart) supplies the formula, valid at or below 50 °F with wind above 3 mph. Convert °C and sustained km/h to °F and mph and back. Outside the domain leave wind chill undefined. [NWS heat guidance](https://www.weather.gov/safety/heat-index) explains why humidity is needed for heat index and radiation for WBGT. Neither index is calculated. Heat uses corrected air temperature and route effort only.
- [Met Office Beaufort scale](https://weather.metoffice.gov.uk/guides/coast-and-sea/beaufort-scale) lists force 6 from 22 knots, about 41 km/h. This is a reference for sustained wind at sea. The hiking veto and all gust bands are ARET assumptions.
- [NOAA solar equations](https://gml.noaa.gov/grad/solcalc/solareqns.PDF) provide fractional year, equation of time, solar declination and 90.833° sunrise/sunset zenith. The daylight margin and veto are ARET choices.
- The API contract and weather service supply the precipitation likelihood criterion of 50%, three-hour freshness, cell data and WMO codes. Only temperature has already been adjusted to the route elevation. Wind, gusts, visibility, cloud, freezing level and precipitation are grid forecasts from roughly 7 km cells. Ridges can differ materially. No additional lapse rate is applied.

### Initial bands for review

Except for the existing rain probability rule, **all attention and exclusion boundaries are provisional ARET product choices**. They have no validated predictive accuracy. Boundaries include equality in the worsening direction. Values below the first band in that direction are recorded without a warning. A missing value is never a measured zero.

| Factor | Watch | Elevated | Exclude |
| --- | ---: | ---: | ---: |
| Rain probability, % | ≥20 | ≥35 | ≥50 or backend likely-rain moment |
| Precipitation, mm in an hour | ≥0.1 | ≥1 | ≥5 |
| Sustained wind, km/h | ≥20 | ≥30 | ≥41 |
| Gusts, km/h | ≥30 | ≥45 | ≥60 |
| Heat, °C | ≥25 | ≥30 | ≥35 |
| Cold, °C | ≤5 | ≤0 | ≤−10, also see frost veto |
| Wind chill, °C | ≤0 | ≤−5 | ≤−15 |
| Visibility, m | ≤3000 | ≤1000 | ≤200 |
| Freezing level minus passage elevation, m | ≤300 | ≤100 | ≤0 |

- Cloud cover ≥80% raises attention. Cloud alone does not establish fog. WMO 45/48 raises fog attention. Visibility ≤1000 m or fog at a demanding passage excludes it.
- Treat absolute slope ≥25% or mapped EE, EEA variants, T3–T6 or EAI as demanding for these interactions. At such a passage rain or precipitation raises attention, with a veto from 1 mm/h. An unlocated peak on a demanding hike raises watch only for this interaction. The independent precipitation rule still applies.
- Storm flags, storm moments, WMO 95/96/99, freezing precipitation 56/57/66/67 and heavy rain 65/82 exclude. Other WMO rain and drizzle codes raise attention. Positive snowfall or snow codes raise attention. At least 1 cm in an hour or WMO 75 excludes. Temperature ≤0 °C, freezing level at or below the passage, or precipitation with temperature ≤2 °C triggers possible frost. Snow together with these conditions triggers a combined veto.
- Duration ≥300 min, distance ≥15 km, ascent ≥1000 m or descent ≥1200 m flags a demanding workload. On such hikes a passage at ≥25 °C or ≤5 °C raises thermal attention, with exclusion from ≥30 °C or ≤0 °C. These are susceptibility indicators, not a continuous heat dose.
- EEA, T4–T6 and EAI prompt specialist attention. Always consult local mountain, snow and avalanche bulletins for alpine or snowy terrain. The contract does not identify glaciers or existing ice, avalanche conditions, snowpack stability or route closures. Absence of forecast snowfall does not exclude any of them.

## Ordering and outcomes

The box shows up to two elevated or critical factors. Each timed observation retains its departure, passage time and position. Route maxima have no invented passage. The overview uses the first departure of the displayed window. The Why sheet retains the full list and comparison criteria.

- Green refers only to the weather of a fully comparable window without elevated factors. It says nothing about trail conditions or safety.
- Red takes precedence for a relevant alert or a known veto in every window of a current, consistent forecast. A gap in other observations or an unchecked bulletin cannot cancel an observed veto.
- Amber covers other cases. If the **only** gaps are detailed sample spacing or an unchecked bulletin, apply the same ranking to unblocked windows and label the result indicative at the reported points only. Require at least two comparable windows, valid timings, the return and the same delay and stop checks. Never fill gaps, show an estimated return as advice for this comparison, or expose it through `Comparison.best`. Other gaps prevent even this limited comparison.

A veto in **any** of the three scenarios excludes that window, without compensation. Retain the highest band per factor across the scenarios. Compare eligible windows lexicographically by fewer elevated factors, fewer watch factors, less overlap with adverse hours in the worst scenario, lower peak chance, lower peak amount, greater minimum daylight left and finally earlier departure. Report the first deciding criterion and factors with a lower band in another eligible window. No percentage of safety is calculated.

| Example | Result |
| --- | --- |
| Fully sampled short walk, current verified data, equal weather | Suggests the window retaining more daylight |
| Low rain probability but 72 km/h gusts at every return | No suggested window, return gusts 72 km/h |
| Known storm on the descent | Exclude every window including the affected departure, even as the stop scenario |
| Long route with only three detailed points, no decisive veto | Amber, indicative comparison at the three points only if comparable |
| Tomorrow's bulletin unavailable | Amber unless a veto takes precedence, forecasts remain visible |
| Relevant official alert | Alert above the suggestion box, no suggested window |

## Acceptance and outstanding work for #43

| Criterion | Evidence and remaining work |
| --- | --- |
| Passage times and margin | DIN profile, actual arrival checks, delay and stop scenarios, daylight. Validate the stop model and overnight coverage. |
| Segment-level factors | All returned observations and maxima evaluated. Tommaso needs to review a per-departure sequence of timed samples with distance, arrival, elevation, cell/hour, all RoutePlace fields and per-field coverage. Include grade transitions and return. A storm onset alone does not specify the end of exposure. |
| Three outcomes and explanation | Localized reasons, acquisition age, missing coverage, manual detail and comparative trade-offs. Independent bulletin publication time, validity and freshness are still needed. |
| Validation | Automated engine, UI, theme, layout and existing regression tests. Team and mountain-weather specialist sign-off, real-route validation and physical screen-reader checks remain open. Keep #43 open. |
