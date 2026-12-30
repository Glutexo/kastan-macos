# Kaštan for macOS

[← Documentation](README.md)

Kaštan includes a native SwiftUI application for macOS 13 or newer. It imports the `Kastan` library directly and
is composed against `TransitDataSource`; IDOS is currently its only ordinary built-in source. The toolbar and View menu show
only search modes advertised by the active source. The toolbar uses icons when the mode labels need more space than
the window provides, keeping the full names in tooltips and accessibility descriptions. Result menus and toolbars
omit unsupported email, calendar, PDF, and service-detail actions. Provider-owned timetable and result identities
remain qualified during window restoration, favorites, paging, and export.

Each main window owns its selected data source and its complete search workspace. A source picker appears in the
toolbar only when the app is composed with more than one ordinary provider; with the current single ordinary built-in
provider, IDOS is selected directly and the picker stays hidden. Changing the source starts a fresh workspace for that
window, so query values, results, paging state, and the active search mode never cross provider boundaries. Other main
windows retain their own selections. The File menu's New Window and New Tab commands remain direct while one ordinary
provider is available and become provider submenus when there are more; their Command shortcuts use the focused
ordinary provider, then the last closed ordinary provider, and finally the registry default. Holding Option reveals
Kaštan's deterministic mock provider as native alternate New Window and New Tab choices. The mock never appears in an
ordinary toolbar picker or the favorite-timetable catalog, but an explicitly opened mock window identifies and retains
that source.

macOS restores every main window and native tab together with its provider choice. If there is no window to restore,
the initial window uses the non-mock provider from the main window that closed most recently. Closing a temporary mock
window does not replace that choice; if no ordinary choice is stored, the registry default is used. A provider that is
no longer registered also falls back to that default. With the current ordinary catalog it remains IDOS. Favorite
timetables from every ordinary provider remain available in the shared manager and show their source when more than
one ordinary provider is registered.

## Features

- Connection searches with full-row selectable place suggestions whose icons distinguish municipalities from
  stations and stops. Suggestion metadata and country names in selected places follow the app language.
  In **Settings → Suggestions** or **View → Place suggestions**, choose **All types** (default),
  **Only selected types**, or **Exclude selected types**. Select addresses, boroughs, municipalities,
  railway stations, stops, or accessible entrances independently. The six types follow IDOS's place
  descriptions, not its transport-mode labels. For example, a stop served by trains is still a stop.
  The filter applies before the visible autocomplete limit in connection and departure/arrival station fields,
  including Via. In a restricted mode, submitting an unselected name resolves it against the filtered catalog
  before requesting a journey or board. The same filter applies to name-based queries transferred from
  another search mode, including those opened in another window or tab. Choose a suggestion explicitly
  if several places match; if no allowed place matches, the app asks you to revise the input rather than
  searching an excluded place.
  Exact selections, current locations and already resolved departure boards retain their identity;
  other providers and station-timetable line and direction catalogs are unaffected. Previously hidden
  addresses, boroughs, or municipalities migrate to the corresponding exclusions.
  Choosing a suggestion also preserves its exact IDOS identity, so a station is not broadened to a same-named
  municipality. The selected field marks that identity with a subdued localized type such as municipality,
  train, or bus, clipped to the input when space is limited; editing the field removes the marker and returns it
  to a free-text search. Right-click **From** or **To** in Connections, or **Station** in Departures, and choose
  **Current location**. You can also hold Option and click **Here** beside the field. The station board uses
  the location for either departures or arrivals. Typing the exact localized **Current location** label into one
  of these fields requests the location when the search starts. Editing the field cancels a pending lookup and
  keeps the place you entered. Changing timetables requires a new lookup. A lookup that receives no result ends after
  20 seconds. The menu command is disabled during a lookup. Sources that cannot use coordinates disable location
  actions and interpret the same words as ordinary free text. A single compact journey-time
  control replaces the separate date, time, and Departure/Arrival controls. It sits beneath a Date and time heading at
  the trailing edge of the timetable row and shows the selected mode followed by one space and either lowercase now or
  the localized date and time, with the weekday and month written in full. The full-width mode selector sits above the
  native date and time editors. Right-click the Date and time heading or button and choose **Now** to set both
  fields to the current date and time while keeping the selected mode. You can also click the clock in the lower-right
  corner of the popover or hold Option to reveal Now beside the Date and time heading. The popover
  closes when focus moves outside it. Until either value is edited or a search is submitted, the default follows the current
  moment when the form appears, the app becomes active, and immediately before searching, so an app left open overnight
  does not silently query yesterday. Station-board searches use the same current-moment behavior and compact editor,
  with their Departures/Arrivals mode visible when the popover is closed. The Edit menu contains a Fill Current submenu
  with From Place and To Place above a separator, followed by Date and time, Date, and Time. A separate neighboring
  Swap From and To command handles route reversal without presenting it as a current value. This search-command group
  is visually separated from the native Select All command. Both search commands reveal a collapsed active search
  before applying an action; Connections support every current value and swapping, Departures support the three temporal
  values, and Station Timetables support Date and swapping while unsupported commands stay visibly disabled. A submitted
  search in Connections, Departures, or Station Timetables retains its compact summary when another mode is selected
  and the passenger returns; an explicitly reopened editor remains open across the same switch. Searches also
  support arrival mode and an extensible journey-options builder modeled after native macOS rule editors. The active
  provider advertises every supported journey option independently; the app omits Direct connections only and each
  unsupported condition instead of assuming that connection search implies the complete IDOS option set. Selecting
  the same exact departure and arrival shows inline guidance and disables Search before any provider request can start.
  The question mark next to Journey options opens Advanced search options in Kaštan Help. Examples beside each
  condition show what to enter and how it affects the results. The question mark stays visible when Journey options is collapsed.
  The Help menu and contextual question marks open bundled pages in the app's language in the Kaštan Help window.
  Connections and Station Timetables share the same borderless 24-point direction-swap control between their fields.
  The condition picker keeps Via as an ungrouped route constraint because the connection only needs to pass through its
  place. Means of transport (`Dopravní prostředek` in Czech) is a second ungrouped, repeatable condition. Each row
  combines an operation popup—Only or Exclude (`pouze` or `vynechat`)—with a grouped mode popup. Trains contains only
  the four train quality classes; General contains Bus, Ship, and Other; Buses contains Local, Long-distance, and
  International bus. City transport contains 19 detailed modes, including metro, night buses and trams, replacement
  services, and demand-responsive transport. Kaštan displays only the modes published for the selected timetable.
  Only and Exclude are mutually
  exclusive across the complete condition: changing the operation in any row changes it in every transport row.
  Multiple Only rows form the permitted union, while multiple Exclude rows remove their modes from the complete
  catalog. A mode already used by another row is omitted.
  The picker separates the transfer-specific controls under Transfers (`Přestupy` in Czech) and the newer IDOS controls
  under Additional parameters (`Další možnosti` in Czech). Transfers contains the repeatable Transfers condition and
  the repeatable Walking distances (`Přesuny`) condition. Each Transfers row has the concise,
  transfer-context subchoices Maximum number, Minimum time, or Maximum time, followed by that subchoice's number or
  duration editor. Each Walking distances row combines Maximum distance to walk, Maximum distance to walk when Urban
  Public Transport is available, On foot between stops, and Between stops of the same name in one subchoice popup. The
  first two use a duration editor and the latter two use a Boolean value popup. Additional parameters contains the
  repeatable Only connections, Prefer, Carrier, and Line conditions. For Carrier (`Dopravce`) and Line (`Linka`),
  enter one carrier name or line number or name per row. Use the plus button on a row to add another item to its list.
  Each list has its own Only or Exclude operation. Changing it on one row applies it to every row of the same kind.
  Clearing or removing all entries disables that filter. Each Only connections row has a value popup
  for Wheelchair
  accessible connections only, Low-floor lines only, Wheelchair accessible connections (trains), Connections for
  passengers with children (trains), Connections for passengers with bicycles (trains + buses), Trains without
  compulsory seat reservations only, With beds/couchettes, or Without beds/couchettes. Each Prefer row
  offers busy routes or trains instead of buses. The four conditions with subchoices can be repeated to select distinct
  subchoices, and each popup omits values already selected in another row as well as values unsupported by the active
  timetable. The two accommodation subchoices are mutually exclusive because they configure opposite values of the same
  IDOS control; omitting both leaves it unrestricted. Kaštan loads the published search options from IDOS when the
  timetable changes. Once they load, it keeps the rows supported by the new timetable and removes unavailable rows.
  For example, Trains, Trains + Buses, and All timetables offer accommodation and compulsory-reservation filters.
  PID and IDS JMK offer the separate wheelchair-accessible connections filter. Both the additional filters and
  the individual means of transport depend on the selected timetable.
  If the form fails to load, use Retry journey options to load it again.
  Both group headings are non-interactive, while separators keep
  ungrouped Via and the groups visually distinct. Via presents the same timetable-aware IDOS place suggestions and
  application-wide place-type filters as the route endpoints,
  retains the exact selected object, and returns to free-text interpretation after editing or changing the timetable.
  The maximum-transfer subchoice presents a compact, left-aligned number field with native stepper arrows. Time-based
  subchoices use compact popups containing the values accepted by IDOS: the minimum offers Standard or 0, 1, 2, 3, 4,
  5, 10, 20, 30, or 60 minutes; the maximum offers 10, 20, 30, 45, 60, 120, 240, 360, 480, 720, or 1,080 minutes;
  and both walking limits offer 0, 5, 10, 20, 30, 45, or 60 minutes. Whole-hour values are labeled in hours; Czech
  minute and hour values use their complete grammatically inflected unit names. The two Boolean Walking distances
  subchoices use compact popups that state both outcomes explicitly. On foot between stops offers also at the
  beginning/end or only during transfers and defaults to the former; its Czech values are the concise
  `i na začátku/konci` and `jen při přestupu`. Between stops of the same name offers
  between any stops or only stops of the same name and defaults to the former; the corresponding Czech values are
  `mezi libovolnými` and `jen stejného jména`. Selecting an Only connections or Prefer
  value activates its provider option until the row is removed.
  Every editor shares one row height
  and follows a selection-independent condition menu sized from the
  complete localized catalog. Every row retains its minus action; removing the sole condition from a source that
  supports Via resets that row to an empty, inactive Via field instead of removing it, then disables the minus action
  until the row becomes active again or another row is added. Secondary popups size from their current values instead
  of reserving the width of the longest menu entry. At the main-window minimum they share the available space and only
  then truncate longer selected titles with an ellipsis; their menus, hover help, and accessibility values retain the
  full wording. The stable condition selector, value controls, and both fixed row actions remain usable at that
  width. Compact search insets keep every control inside the content edges. Summaries retain
  locale-aware transfer wording. Departure/Arrival
  remains visible on the compact journey editor. The journey-options heading shares one level with Search. Expanding it
  or holding Option reveals the Direct connections only checkbox beside the heading; after the user first toggles it, it
  stays
  visible for the lifetime of that search window even without Option, after collapsing the options, and after clearing
  it again. Expanded full-width conditions appear below without moving the action row. Either the arrow or heading
  toggles the conditions. For IDOS, which advertises both controls, Direct connections are represented by a
  maximum-transfer condition set to zero and are mutually exclusive with a positive maximum-transfer value and both
  transfer-time conditions. Selecting the checkbox, or entering zero as the maximum number of transfers, enables
  direct-only mode, keeps or adds the zero-transfer row, and removes both transfer-time rows. Clearing direct-only mode
  removes the zero-transfer row. The previous positive transfer count and both time values remain remembered; manually
  adding any of these subchoices later restores its last value instead of its default. A source that advertises Direct
  connections only without the maximum-transfer option still gets the checkbox, without an unsupported synthetic row.
  The compact search summary places Departure or Arrival directly before the requested date and time. After a supported
  search, right-clicking that summary offers Find departures, Find arrivals, and Station
  timetable actions, without adding another visible control. The File menu exposes all three actions at its root in
  the same order and with the same labels. A search-level Station
  timetable action carries over its timetable, date, and submitted direction stops, clears any older result, and
  focuses the empty required Line field. The header's board actions use the submitted date, time, and timetable, with
  the origin for departures and destination for arrivals. Every displayed connection adds all three actions in that
  order to its ellipsis and whole-card context menus. Its board searches use the connection's matched origin and exact
  departure instant or its matched destination and exact arrival instant, which may fall on another civil day. Each
  concrete service row offers all three actions as well; its Station timetable transfer uses that leg's line, matched
  endpoints, and own departure day, while its board searches use the matching endpoint, instant, and mode. Every
  complete transfer searches immediately in the chosen destination.
  Every transferred-search menu condenses its three destinations into one item. Holding Option changes each item into
  its new-tab action and adding Shift changes it into its new-window action; the title and symbol follow the selected
  destination. When multiple search modes are available, their items form one uninterrupted group in toolbar order.
  A new tab joins the active native tab group before its first
  display, without briefly appearing as a separate window. Main-window tabs use the active route, station, or search
  mode as their titles so parallel searches remain distinguishable; station-board titles append a lower-case
  departures or arrivals label to the station name.
- Station departures and arrivals with station-only suggestions that retain the selected station or stop identity.
  After a supported search, the compact submitted-search header and every service row offer Departures and Arrivals
  actions followed by one Station timetable action. Both board modes reuse the visible stop, day, and time;
  opening a Station timetable places that stop at the start of the direction, clears the other side, and focuses the
  empty Line field. A service-row transfer uses the provider-matched stop, displayed time and exact
  civil day when supplied, plus the row's line and opposite endpoint. Its complete Station timetable opens
  immediately. Every action reuses the established Option and Option-Shift destination alternatives.
- MHD station timetables with line and direction suggestions, single-day or whole-week schedules, selectable
  route stops, optional tariff zones and platforms or stands, lockout labels, keyed departure explanations,
  timetable-wide notes, and links back to the matching IDOS result. Selecting ODIS, IDOL, IDSOK, IREDO, DÚK, IDPK,
  IDZK, or IDESKA adds its complete Municipality picker. Their initial choices match IDOS: Ostrava, Česká Lípa,
  Hranice, Dvůr Králové nad Labem, Ústí nad Labem, Plzeň, Uherské Hradiště, and České Budějovice,
  respectively. Changing the municipality clears the previous line and direction before all three fields request
  suggestions from the newly selected local catalog. Municipality and Line share one row at every supported window
  width, directly associating the local catalog with its available lines.
  They align below Timetable and Date and reuse the matching control widths. Line suggestions use the transport icon
  supplied by IDOS, such as 🚌 for a bus or 🚋 for a tram, instead of presenting the line as a generic place. At compact
  widths, the Stops/Timetable result choice survives visiting another search mode in the same window. Both the compact
  submitted-search header and the line-and-direction result header offer one Connections action followed by
  Departures and Arrivals. The submitted header uses its entered endpoints, while the result header uses the
  endpoints returned by the provider; departures use the direction's origin and arrivals its destination. Because a
  station timetable selects a date without a time, all three transitions use the current clock time on that service
  day. Their menu actions follow the same modifier alternatives as other
  transferred searches. An ordinary route-stop click selects that stop in the current timetable.
  Every stop, including the currently selected one, offers Connections, Departures, and Arrivals actions
  in its context menu. All use the provider-returned stop and the timetable's selected service day
  with the current clock time; Connections continues toward the displayed destination, or back toward the opposite
  endpoint when invoked on the terminal stop. An ordinary click selects the stop in the current timetable,
  Command-click opens it in a new tab, and Shift-Command-click opens it in a new window. The independent main window
  or tab retains the submitted catalog, municipality, line, direction, date, and whole-week setting while selecting
  the requested stop. Schedule
  headings spell out the weekday and month and follow the selected language's capitalization, such as lowercase Czech
  `středa` and uppercase English `Wednesday`. The route, explanations, and notes use icon headings. Route stops use
  the same connected circular timeline as complete service routes. Its neutral section
  leads into an accent-colored continuation from
  the selected stop through the final stop, with centered marks at the route endpoints and selection. Selection
  accents do not dim the stop content: optional metadata and expanded notes retain the same adaptive secondary color,
  including on the selected row. Explanations such as `A: …` are separated only when their key occurs beside a
  concrete departure. Departure minutes stay in stable columns across hours and wrapped rows. Each marker appears as
  smaller secondary information attached to its minute without shifting later departures and reveals the matching
  explanation on hover. When the active data source advertises Station Timetable departure resolution, selecting a
  rendered departure asks that provider to resolve its dated run on demand and opens the complete route,
  with the selected stop highlighted through the searched direction. Its context menu provides Connections,
  Departures, and Arrivals actions, with the shared modifier alternatives for choosing their destinations. The
  provider-resolved stop, date, and timetable minute also seed the arrivals query. Every complete transfer searches
  immediately in its destination.
  Force Clicking it performs the same on-demand lookup and presents a compact
  complete-route preview at the detail view's minimum supported width without also opening a window. Right-clicking
  a departure separates those navigation choices from its calendar, PDF, and sharing actions; the selected export or
  sharing action performs the same on-demand lookup and then continues with that exact dated service. Times after
  midnight and Whole week grouping follow the selected
  provider's own resolution semantics; IDOS keeps its following-day and nearest Monday–Sunday occurrence rules inside
  the IDOS adapter.
  Explanations also appear in their own
  collapsed disclosure immediately below the timetable, while general notes remain in a separate collapsed disclosure
  at the very bottom of the complete result in both wide and compact layouts. Both expand into selectable text while
  retaining their interactive links. At
  readable widths, route stops and the selected stop's timetable each receive exactly half of the available result
  width. When two readable columns no longer fit, a Stops/Timetable switch appears between the route heading and its
  content and displays one section at a time instead of stacking the timetable below the stops.
  Schedule tables expand evenly within their half and fall back to horizontal scrolling only when their readable
  minimum widths no longer fit. A direction that
  wraps across lines remains vertically centered beside the line name, while single-line headings retain baseline
  alignment. Notes saying that a service skips listed stops use the route symbol instead of a generic information
  marker. Expanded stop-note text shares the leading edge of the stop name and optional metadata. Common stop
  properties appear directly after the stop name as semantic emoji: request
  stops use 🔔, wheelchair accessibility uses ♿, rail stations use 🚉, Metro transfers use 🚇, and traffic
  restrictions use 🚧. Hovering a symbol or using VoiceOver reveals the localized note. Unrecognized
  operational notes retain their complete text. The compact **Date** control edits the service day.
  The closed button shows **Today** for the current local day and the full date for any other day.
  At midnight the label updates while the selected service day stays the same.
  Right-click the heading or button and choose **Today** with the calendar icon. You can also hold Option to reveal
  **Today** beside the heading or click the calendar in the lower-right corner of the popover. All three actions preserve the
  **Whole week** setting, which remains visible in the closed control when enabled.
  In Station Timetables, dated service notes such as a connection that runs or does not run on listed dates, or
  runs through a named date such as `3.XII.`, open an interpreted operating calendar. Working-day rules compose with
  dated exceptions and exclude weekends and Czech public holidays, while numbered weekday rules such as `v 6,7`
  or `v 1-6` restrict a dated operating range to the selected weekdays. The IDOS `+` symbol adds Sundays and Czech
  public holidays, so `v 6,+` means Saturdays, Sundays, and public holidays. An operating-day clause after a dated
  non-running range likewise restricts only that exclusion. Positive and negative dated exceptions then override
  the recurring rule. One-sided boundaries such as `od 2.X.` extend to the corresponding timetable-validity edge
  even when combined with other listed dates. The calendar marks running and non-running days only within the
  validity interval printed by IDOS for the current timetable; days outside that interval remain visibly out of scope.
  Notes whose subject applies only on numbered weekdays, such as refreshments `v 1-5,7`, open a separate note
  calendar whose legend says whether the note applies instead of implying that the service itself runs. Only the
  numbered-weekday clause is linked in these notes; notes describing whether a service runs remain linked in full.
  Web addresses and phone numbers in timetable notes, service information, and route-stop notes open as links.
  The Slovak state-border abbreviation `št.hr.` remains plain text.
- A genuine AppKit toolbar centers a complete mode control for switching between Connections, Departures, and
  Station Timetables while preserving each search's state. The main window keeps the search title in the native
  tab and Window menu and leaves the toolbar row available for controls. Each window manages its own toolbar items. Visibility
  priorities keep the mode control intact, and its natural width follows the localized labels without stretching the final
  segment. Share and Print sit together after Refresh when connection results are available.
  macOS moves secondary actions into its native overflow menu when a compact window cannot show them
  directly. The same actions remain available from the app menus. Search-mode commands stay in View.
  About Kaštan opens the
  app information window from the Kaštan menu.
- Timetable pickers group the 118 currently published IDOS choices into general rail and bus choices, integrated
  transport systems, and city networks.
  In Connections, Departures, and Station Timetables, open **Timetable** and type all or part of a name
  or IDOS timetable ID, or a [Kaštan CLI shortcut](https://github.com/Glutexo/kastan-cli/blob/main/docs/cli.md#timetables).
  For example, both `vlakyautobusymhdvse` and `mhdvse` find **All timetables** where available.
  Hold Option (⌥) in the picker or in **Settings → Favorites** to see each timetable’s ID followed by its
  shortcuts in smaller, muted text on a separate line below the name. Rows keep their height in both
  lists, so pressing or releasing Option preserves the scroll position. The picker keeps its compact
  width. For example, IDS JMK / Brno shows
  `idsjmk, jmk, brno, bm` and ODIS shows `odis`. Release Option to hide the hints.
  You can search by ID or shortcut at any time. In the picker and Favorites you can also type
  the beginnings of words in order. Both `vla aut` and `tra bu` find **Trains + Buses** in either
  interface language. Enter `ž n s`, `z n s` or `ž sá` for Žďár nad Sázavou. You can omit
  connecting words such as `nad`, `na` and `a`. For `v mez`, both Meziříčí networks appear.
  The search ignores case and diacritics. Exact ID and shortcut matches appear first. When there is
  an exact match, other results match by name or by the start of an ID. Each supported timetable
  appears once. For example, type `v` for trains, `a` for buses,
  `va` for both, `jmk` for IDS JMK, `fm` for Frýdek-Místek or `žr` for Žďár nad Sázavou.
  Both `únl` and `ul` find Ústí nad Labem. Shared initials show both choices. For `vm`, select
  Valašské Meziříčí or Velké Meziříčí. For `kno`, select Klášterec nad Ohří or Kostelec nad Orlicí.
  Click a row or use the arrow keys and Return to choose it. Dismissing the picker leaves the current
  timetable unchanged. Clearing the search restores the full list and favorite shortcuts.
  Trains is selected until the user chooses another timetable; the most recent valid choice for each data source
  initializes new workspaces, including after app relaunch. If that choice is no longer in the current catalog, the
  search mode uses its regular default. The deterministic mock catalog is excluded from this preference and always
  uses its declared default after relaunch. Station Timetables offer that shared rail default together
  with the complete current IDOS integrated-system catalog — PID, IDS JMK, ODIS, IDOL, IDSOK, IREDO, DÚK, IDPK,
  IDZK, and IDESKA — and all 104 standalone city networks currently published by IDOS while omitting unsupported
  broad combinations such as All timetables. Prague remains available through PID rather than a duplicate standalone
  city catalog, matching IDOS.
  Persistent favorites repeat in their own first section without disappearing from the catalog, and the favorite
  button stays consistently close to its picker across all three search modes without overlapping it, with the
  standard wider separation retained in the wide search layout.
  Click the star to add or remove the selected timetable. Right-click it and choose **Manage favorites…**
  to open **Kaštan → Settings… → Favorites** without changing the selection or its star.
  The Favorites pane uses the same live search by name, ID, and shortcut.
  Clear the field to see all groups again. Click a row to
  toggle its star. Changes apply immediately to all search windows and leave hidden favorites untouched.
  Every editable search presents this timetable choice first, above its route or station fields, so the transport
  context is visible as part of the basic query before any place is entered.
- Search forms stay only as tall as their current controls above independently scrollable result areas, with matching
  visible insets for their leading controls and an equally wide trailing Search action in all three modes, then collapse
  into low query summaries after
  submission with an explicit action for returning to the editable form. A main window without a saved size defaults
  to the narrowest width that places Timetable immediately beside Date and time with the compact standard gap, without
  moving the connection or station-board time mode below the date and time controls or clipping fields and actions at
  the window edge. macOS restores the last user-selected supported size thereafter; a legacy saved width below the
  minimum expands to that minimum when its window opens.
- Submitting changed connection criteria replaces the previous result list with a progress indicator until the
  fresh response arrives. A completed search without matches shows dedicated no-results guidance instead of retaining
  the initial instruction to start a search. Connection and station-board paging still extends results chronologically
  without replacement: pulling past the top loads earlier results, while pulling past the bottom loads the following
  results and removes duplicate rows. Refresh in the toolbar or the View menu (Command-R) repeats the last submitted
  connection, station-board, or station-timetable query and establishes a fresh paging session when applicable.
  Refresh uses the submitted criteria even while the next query is being edited. Existing results stay visible until
  the refresh succeeds. The connection paging error banner invokes the same action.
- Native tabs and windows, including independent complete-connection and resizable
  service-route windows. Every provider-specific File menu action opens a fresh primary search window or tab; even two
  windows for the same provider retain distinct restorable identities. Supporting detail scenes open only from the
  related result and never appear as generic new-window choices. A connection opened
  in its own window presents its email, export, and sharing actions as
  individually visible controls in the native toolbar instead of repeating the result-card action menu, and
  each of its services can still open a separate complete route. The active connection or service detail repeats
  every toolbar action in the File menu, with all commands disabled while an export or Mail draft is being prepared.
  The File menu omits actions that the active data source does not advertise.
  Complete connections and service routes open at their compact 400-point minimum. When
  scrolling hides the connection's main time range, that range moves into the window title until its content label
  is visible again. Complete connections and service routes also have Refresh in the toolbar and View menu. Pull
  down past the top of either detail to run the same refresh. It retrieves the latest provider details and updates
  live delays when IDOS returns a current position report for the service.
- Connection cards, complete connections, and complete service routes share their permanent link by default.
  Holding Option changes that same action to Share Text. The shared text follows the app language and the CLI's
  default human-readable layout, including its semantic emoji and the complete route for a service, while omitting
  terminal-only ANSI color and emphasis codes. Share Text remains available when IDOS does not supply a permanent
  result link and becomes the primary sharing action for a data source that does not advertise permanent service
  links.
- Use Select Connection or Deselect Connection in a result's action menu, or hold Option to reveal the checkbox
  next to each card's ellipsis menu. The checkboxes stay visible while any connection is selected or Option is
  held. When Connections has results, the main window toolbar and the File menu offer Share All and Print All.
  They use every loaded result, including earlier or later results added to the list. Checking a connection scopes
  both commands to the selection and puts its count in their labels, such as Share 2 selected connections and
  Print 2 selected connections. Press Command-P in the results window to print the current selection or all loaded
  connections when none are selected. Sharing opens the macOS picker with one text itinerary and each available
  permanent link.
  Printing opens the macOS print dialog, where its PDF menu can open the itinerary in Preview or save it as a PDF.
  Hold Option in the toolbar or File menu to download the same itinerary directly as a PDF. The toolbar button
  keeps its width when its icon changes. The download uses the same selection and pagination as printing.
  Both actions follow the displayed order. Loading earlier or later results keeps the selection, and starting a new
  search clears it.
- Connection cards and complete connections offer Send by Email when IDOS supplies the data needed for that result.
  Activating it normally opens a confirmation sheet with IDOS's localized default message and generated PDF and
  calendar attachment names, extends the IDOS website attribution with Kaštan's GitHub project URL, and keeps the
  complete message editable. Holding Option while activating Send by Email bypasses that sheet and opens an unsent
  draft directly in Mail, with IDOS's localized description as its subject, the same credited message followed by a
  rich HTML summary of the selected connection, and both generated attachments. The summary follows the app language
  and the CLI HTML layout, including semantic transport symbols, emphasized times, and IDOS line colors. Its route
  metadata uses aligned labels and values, and the complete draft keeps one system typeface while retaining the visual
  hierarchy; Mail leaves the recipient for the passenger to enter. Inside Kaštan's sheet, each attachment
  opens independently in the default macOS application when selected, without sending the email. Holding Option there
  changes the attachment rows to Download; selecting one then saves it through the native macOS save panel instead of
  opening it. The sheet accepts one or more recipient addresses separated by commas or semicolons. Kaštan sends the
  address list and message to IDOS only after explicit confirmation and does not retain them after the sheet closes.
  IDOS generates and delivers the in-app attachments; delivery and attachment errors stay in the sheet for retry.
  If preparing the direct Mail draft fails, Kaštan instead presents an alert named for that action with the complete
  error message.
- Connection summaries show the journey duration and the number of transfers whenever an itinerary is available.
  Walking legs are included in the route without adding transfers of their own.
- Choose **Kaštan → Settings…** (Command-Comma) to open **Results**, **Suggestions**, or
  **Favorites**. **Results** controls
  connection badges, item details, delay information, alternating row backgrounds, and replacing symbols with
  text. **Suggestions** controls which IDOS place types appear as you type and how unselected names are
  resolved. These two panes share their settings with the View menu. Changes apply immediately to all windows and persist across launches.
  Below the switches, a heading sits just above the recessed box with the live, read-only preview.
  A sample journey with a transfer shows the
  shortest-journey badge, carrier names, a delay, alternating rows, and an accessibility symbol or its text.
  The sample suggestions show which place types remain visible. Both examples work offline and leave searches
  in other windows untouched.
- Show connection badges is off initially. When enabled, connection cards mark direct journeys with a right arrow
  and every connection tied for the shortest displayed duration with a lightning bolt. Complete-connection windows
  follow the same setting. When the localized badge label does not fit on one line, the badge shows only its SF
  Symbol and reveals the label on hover.
  Show item details is also off initially. Enabling it reveals details such as carriers and full bus line
  numbers in connections, station boards, and service titles when IDOS supplies them, for example `Bus 980 (863980)`.
  IDOS's typical departure or arrival punctuality appears next to the service name as a green history symbol for
  usually on-time services or a yellow one for usually delayed services. Hovering the symbol or using VoiceOver
  reveals the wording. Replace symbols with text shows that wording in the same color. Clicking from a connection
  or its service detail opens the available daily departure and arrival delays for the selected leg. The question-mark
  button in that report opens Source of delay data in the Kaštan Help window.
  Show delay information is on initially.
  It controls current status, estimated times, and delay history indicators in connection results, complete-connection
  views, station boards, and service routes.
  In result rows with Show item details off, nonzero offsets appear beside the service name, for example
  `+23 m` for a delay or `−3 m` for an early service. Hovering the value and VoiceOver reveal the full localized
  status. With Show item details on, a full badge shows the localized status, including when the service is currently
  on time. A neutral “Delay is not expected” badge indicates a forecast and leaves the scheduled times unchanged.
  For live reports the badge, compact offset and estimated times share a color. Green covers on-time services, early
  running and delays up to five minutes. Delays of 6–15 minutes are yellow, 16–30 minutes orange and longer
  delays red. A nonzero offset also adds a smaller estimate next to each scheduled departure or arrival time
  for that service. Connection summaries use the offset of the service at each endpoint, and the time range stays
  visible as you scroll through the complete connection. Service route windows and previews show the full wording in
  a tinted badge for the selected run's current status or delay history statistic. The badge stays beside the date
  at the top as you scroll through the stops, regardless of Show item details.
  The clock or history icon accompanies the badge text when symbols are enabled. Clicking either live delay presentation
  for an IDOS service opens its position report. Force Clicking anywhere on the service row, including the delay,
  opens only the service preview. The route appears in the position report heading, above the last reported station,
  scheduled and actual times, and the current delay when IDOS supplies them. The question-mark button opens the
  article about the service position in the Kaštan Help window. Holding Option shows a phone button that opens
  the article about requesting a train's position by SMS. The two articles link to each other. The position article
  also links to Source of delay data, which cites the provider's explanation of where current delay reports come from.
  The original times follow the timetable. The estimates use the offset from the loaded results, which you can
  refresh to retrieve the latest status available from IDOS. Station timetable grids display their published
  schedules. Connection-service rows always show their
  departure platform beside the service symbols with complete localized wording such as `platform 1`. A railway pair
  uses `platform 2, track 3`, so the two numbers remain unambiguous. Each value stays on one line and falls back to
  IDOS's compact source form, such as `1` or `2/3`, only when the complete phrase does not fit; hovering it and
  VoiceOver retain the complete wording in either form. Slash-containing platform or stand identifiers on other
  transport modes remain unchanged. Connection rows omit tariff zones, which the compact summary cannot associate
  clearly with either endpoint and IDOS does not show in connection results. Station-board
  rows still reveal via descriptions, station-scoped
  tariff zones, and platforms or stands. Both row types always preserve the passenger facilities and restrictions
  printed beside a service by IDOS. In connection results, replacement bus and traffic restriction notices appear
  between the departure and arrival of the legs for which IDOS reports them. Traffic restrictions have a subtle
  orange background in results and detail windows, with an orange system warning triangle when symbols are enabled.
  Clicking or Force Clicking a result's restriction notice opens the service detail scrolled to Traffic restrictions
  when the provider supplies that section.
  Service symbols use semantic emoji by default and expose the complete wording to VoiceOver and on hover.
  Kaštan translates familiar IDOS messages between Czech and English in service and stop notes, timetable
  legends, position reports and shared text. This includes accessibility, reservations, accepted tickets and
  transfers. Weekdays and common network errors also follow the app language. Names, links and unrecognized
  notices retain their original content. Symbol selection and service calendars use the original IDOS data.
  Option-clicking an emoji opens a selectable popover with the exact phrase, regular-expression, or structural
  classifier rule that matched the IDOS wording. The popover neither repeats that wording nor substitutes the
  resulting category name or emoji for the rule. Low-floor vehicle
  notices use ♿, the same marker as other accessibility wording, instead of the generic ℹ️ marker. The global, persistent Replace symbols with text
  setting replaces those service symbols and recognized
  stop-note emoji with localized descriptions. The setting is off initially. It applies equally to
  connection results, station boards, station timetables, complete result windows, and Force Click previews. Station
  timetables, complete service windows, and previews continue to show tariff zones, platforms, tracks, and distances
  beside concrete stops. With item details enabled and symbols retained, zones and stop positions move directly after
  the stop name and emoji as smaller secondary values such as `50,51` and `2/3`; hovering or VoiceOver expands them
  to localized wording such
  as two individually listed zones or `platform 2, track 3`. Replacing symbols with text instead keeps that expanded
  wording below the stop name, while distances remain below it in either form. Hovering a
  compact stop-note emoji shows the localized note. Option-clicking that emoji opens a selectable popover with
  only the exact phrase-matching rule that selected the emoji, without repeating the note.
  Complete-route markers remain centered beside each stop title whether optional metadata is visible or hidden.
  Stop-note meaning remains visible independently of the item-details choice and the selected symbol-or-text form.
  Show alternating row backgrounds is another global, persistent setting and is enabled initially. Its subtle adaptive
  bands distinguish neighboring station-board rows, connection-service rows, complete and station-timetable route
  stops, and station-timetable hour rows. Turning it off restores uniform data-row backgrounds without changing cards,
  search forms, suggestions, or the native favorite-timetable list. Complete-route bands keep balanced vertical space
  around each stop and inset the timeline, stop content, and time from their horizontal edges.
  Complete service information is independent of the compact row setting and starts collapsed beneath its own
  route-level disclosure heading.
  Cards always retain line colors and transport symbols. The route summary appears when the itinerary lacks one
  or both of its endpoints. Right-clicking anywhere on a connection card
  opens the same action menu as its ellipsis button, including Select Connection or Deselect Connection.
  Option-click the ellipsis to also show Copy detail reference when IDOS supplies a permanent link.
  This copies the compact reference used by the Kaštan CLI.
  One click on the connection header opens the complete journey in its own window. Hold Option while clicking
  to reveal the compact IDOS detail reference below the journey times, if available. Click it to copy it for use with
  `kastan connection-detail` or `kastan delay-history`.
  A trackpad Force Click on the header opens a compact preview of the same details, including Connection
  information and Fare when available.
  Right-clicking a particular service row stays scoped to that service and
  offers its own preview followed by calendar, PDF, and sharing actions rather
  than falling through to the enclosing connection. All available detail actions are selectable on the first menu opening;
  the chosen action loads the complete service data only when needed and then continues automatically. The same
  service-specific menu is available on station-board rows. A trackpad Force Click on either kind of service row
  opens the identical compact complete-route preview at the detail view's minimum supported width. An ordinary
  service click opens the selected service's detail window, including while
  another service-detail window is already open.
- In route stops and search results, documented Czech–Polish station-name pairs show the Polish name in smaller,
  secondary text inside the parentheses, as in `Český Těšín (Czeski Cieszyn)`.
  [Documentation of bilingual station names](https://dokumenty.osu.cz/ff/journals/studiaslavica/28-1/SS_24-1_Drapa.pdf#page=5).
- Connection and service detail windows and their Force Click previews show Traffic restrictions above the general
  information when IDOS publishes a description. The section is visible immediately and keeps the original wording
  and clickable links to the provider's notices. A trailing list of linked sections appears as indented bullets,
  with an en dash between station names and each link retaining its own destination. A service opened from a
  connection shows the section when IDOS marks that leg as affected. The complete connection shows the notices
  published for the itinerary.
- The complete connection window shows Connection information beneath the service rows when IDOS publishes
  itinerary-wide remarks, including carrier contacts and links. Identical remarks appear once. Fare follows it
  when IDOS publishes indicative basic fares. Both sections start collapsed. Expand Fare to see each priced
  section and its tariff descriptions in travel order. If the request fails, use Retry loading connection details.
- A dated service window or Force Click preview requests the indicative basic fare as it opens. It uses the
  highlighted segment of that run, or the full route when no segment was selected. Fare appears collapsed
  below Service information when the provider returns fares for those stops. If the request fails, use
  Retry loading fare.
  Fare descriptions mark paper tickets, cash, payment cards, transit cards, electronic and mobile tickets,
  and SMS tickets with emoji beside the matching words. Replace symbols with text in the View menu displays
  the tariff wording on its own. Both modes use en dashes between parts of a fare description
  and preserve hyphens within names and zone numbers.
- Long service routes in independent windows and Force Click previews initially bring the departure stop from the
  originating search toward the top. The window leaves a safe clearance below its toolbar, while the preview leaves
  slightly more against its rounded edge. The scroll position is limited by the route's real end: a departure near
  the final stop remains lower when there is not enough following content, with no artificial trailing space. When
  the departure is already the first stop or the complete route fits in the viewport, the natural position is
  preserved. The search-relevant segment remains highlighted without implying live vehicle position. When scrolling hides a
  service date, the date moves into the window title until its content label is visible again. Right-clicking any
  stop-and-time row offers one Connections action, followed by Departures, Arrivals, and Station timetable actions
  when the active provider supports them. Departures and Arrivals use the matching displayed event at that stop,
  falling back to its other time when only one is available. Their civil dates remain distinct when a stop's dwell
  crosses midnight. Connections uses the chosen direction's origin time; every transfer advances the service's initial
  date after a midnight crossing.
  Connections and Station timetable searches from any earlier stop, including one before the highlighted segment,
  continue toward the destination of the originating search; invoking either action on that destination uses the
  highlighted origin. Stops after that destination continue toward the service terminus. At the terminus itself, the
  service origin supplies the other endpoint. Without an originating segment, the same complete-route fallback
  applies.
- A service window or Force Click preview shows the replacement bus notice above the route when IDOS supplies it.
  A bus symbol also marks each stop that IDOS explicitly labels as served by the replacement bus. The notice and stop
  symbols expose their localized wording on hover, and Replace symbols with text displays that wording directly.
- Complete service information starts collapsed in a disclosure card below the route, styled like Fare. Expanding it
  reveals selectable text whose visibly separated rows use semantic emoji for replacement buses,
  onboard amenities, sleeping and couchette cars, through coaches, on-route train-designation changes,
  first-class availability and second-class-only restrictions, self-service passenger handling, accessibility,
  family and bicycle services,
  tickets, baggage, passenger and reservation restrictions, cancellation policies, routes including skipped-stop
  instructions, carriers, and calendar-backed operating rules. Country codes in border-crossing notes appear as flags.
  Hovering over an individual flag shows its two-letter country code in a tooltip. The note emoji use plain
  symbol styling, and web and telephone links are underlined.
  Replace symbols with text displays the original country codes.
  Warning headings such as `UPOZORNĚNÍ:` use ⚠️, and notes requiring passengers to book stops marked with a phone
  symbol use 📞. Both markers also appear in station timetable notes.
  Tariff measures use 🎫. Zone descriptions between stops use 🗺️ and appear indented under the heading,
  including when you share the service as plain text.
  When a structured data source supplies those categories directly, the app retains them unchanged instead of
  applying IDOS text rules; unstructured service and stop notes continue to use the shared text classifier.
  Carrier contact rows use their `name; address[; phone]`
  structure instead of an operator-name list. Dining and bistro cars are visually distinct from lighter
  refreshment trolley or vending-machine service, while tickets accepted from integrated transport systems
  are distinct from carrier fares and broader fare conditions. A single selection can span multiple rows while
  retaining clickable web-address and phone-number links and the standard macOS copy command. Each leading semantic
  emoji is an Option-click target for the same rule popover used by compact service summaries. The popover opens
  beside the selected emoji instead of attaching to the edge of the complete text flow. Dated operating exceptions
  open a service calendar backed by the exact running, non-running, and unavailable day states returned by the active
  data source's date-limit facet; their colors are not inferred from the note text. The calendar presents only
  the months supplied by that source and initially scrolls to the current or nearest available month. Option-clicking it
  identifies the active data source as the supplier of those exact days. Calendar dates use the civil service-day
  zone carried by the provider result, so traveling Macs do not shift a day at zone boundaries. If the source does not
  supply exact states, the detail keeps the original note
  readable without substituting a prose-derived operating calendar. Separate note-applicability calendars continue
  to explain the weekday condition recognized in that note. Station Timetables have no concrete dated service ID,
  so their operating calendars continue to interpret printed rules, including abbreviated ranges such as
  `17. to 20.VIII.` and same-month lists such as `18.,19.IX.`, inside the validity interval printed by IDOS.
- Permanent connection and service-detail links localized by their data source, shared through the standard macOS
  picker from result controls, contextual menus, and the File menu. Alongside the system sharing services, that picker
  offers Open Link without a redundant standalone result action. Every service-detail action is an individually
  visible control in that window's native toolbar.
- Localized IDOS calendar and PDF exports matching the app language for connection results and dated service
  details. Add to Calendar opens the generated event in the user's calendar application from result menus, service
  menus, station-timetable departure menus, detail toolbars, and the File menu. Holding Option changes that action
  everywhere to Download ICS File and saves the same calendar through the native macOS save panel. Print opens the
  original IDOS PDF in the macOS print dialog from the same locations. Command-P also opens this dialog in a connection
  or service detail window or from an open service preview. With a result's action menu open, Command-P prints that
  connection, service, or station-timetable departure. Use the dialog's PDF menu to open the document in Preview or
  save it as a PDF.
  A service preview has the same print control. Hold Option to switch to Download PDF File and save the original
  document through the native save panel. The originating result control or service row shows progress while
  Kaštan prepares an export without separating that control from the other service-window actions.
  If loading, opening, or saving fails, an alert names the attempted action and preserves the complete error message
  even after a transient menu closes or its result is outside the visible scroll position. When IDOS publishes a
  dated-service link that cannot be reopened, Kaštan resolves the same run from its date and complete route before
  requesting the calendar or PDF.
- English and Czech interface localization. Full dates in Czech search summaries, collapsed date controls, timetables,
  service details, and service position reports spell out the month, as in `1. prosince 2026`.
- An app-information window describing the data source and linking to IDOS, its terms, and the Kaštan repository.
- Bundled Help in Czech and English, available offline from the Help menu and the contextual question marks.
  The sidebar lists the introduction, Advanced search options, About the service position, Train position by SMS,
  and Source of delay data, with the current page highlighted.
  The introduction shows the installed version, describes the data source, and explains how holding Option reveals
  timetable IDs and shortcuts in the picker and Favorites, as well as additional actions elsewhere.
  It includes the same links to IDOS, its terms, and the Kaštan repository as the Help menu.

## Run from Xcode

The project requires Xcode with Swift 6.3 or newer. Open the shared project and run the `KastanApp` scheme:

```sh
open KastanApp/KastanApp.xcodeproj
```

## Build and Test from Terminal

```sh
make build
make test-app
```

Both commands keep their Xcode products in a `.noindex` build directory and unregister the temporary app bundle
after Xcode finishes, so it never becomes an additional Spotlight result.

## Keep One Development Build in Spotlight

Xcode keeps products from different project paths in separate Derived Data directories. Spotlight may therefore
offer several identically named development builds. Build and install one current copy for the signed-in user from
the repository root:

```sh
make install-app
```

The command creates a fresh ad-hoc-signed Debug build in the repository's non-indexed `.build/` directory and
installs `~/Applications/Kastan.app`. Finder and Spotlight display its localized product name, `Kaštan`. The ASCII
on-disk bundle name prevents Spotlight from treating the canonically decomposed form of an accented filename as a
second application result. The command removes the former `~/Applications/Kaštan.app` path during migration.
The bundle icon is formed entirely by the complete chestnut shell, without a separate colored or neutral plate in
Finder, Spotlight, the Dock, or the app switcher. The artwork is fitted into a regular rounded rectangle so its pale
lower-left cut remains visible, while the upper shell grain stays warm brown without forming a separate point. A slim,
evenly inset brown rim follows the whole perimeter as natural shell shading rather than a heavy icon frame. The Icon
Composer source disables additional material highlights and adapts to current macOS appearances, while Xcode generates
a matching flattened icon for earlier supported releases. The running app leaves this bundle icon under macOS control
so every system surface stays consistent.

The checked-in bitmap renditions use the same source artwork and remain reproducible with
`swift Scripts/generate-macos-app-icon.swift` after changing the artwork, radial fit, or contour geometry.

Installation also unregisters every other live build product and stale Launch Services records left by products
that were already removed from temporary or Derived Data locations. It removes the prior copy long enough for
Spotlight to discard its metadata identity, then asks Finder to perform a coordinated installation of the new build.
After copying, it explicitly registers the installed path and removes obsolete Launch Services records. The
installation therefore remains usable from Spotlight when its metadata index is temporarily read-only; the command
reports that fallback and still completes its cleanup.
Xcode retains its intermediate files and recreates a removed product when needed. The first run may ask for
permission to control Finder; this access is required for the coordinated replacement. Run the command again after
local changes whenever the Spotlight copy should be updated. Set `APP_INSTALL_DIR` to choose a different destination
directory.

## Create Download Archives

Create both download archives from the repository root, or select either artifact separately:

```sh
make
make dmg
make source-zip
```

Plain `make` is equivalent to `make dist` and creates both downloads. The artifact names use the app's current
marketing version and are written to `dist/`. For version `0.11.20`,
`make dmg` creates `kastan-0.11.20-macos.dmg` with a Release build stored as `Kastan.app` and displayed as `Kaštan`
for both Apple Silicon and Intel Macs. The image also contains an Applications shortcut. Xcode gives this local
build an ad-hoc signature that preserves the app sandbox and hardened runtime, but it is not signed with an Apple
Developer ID or notarized.
Gatekeeper can therefore require the user to explicitly approve the first launch; a seamless public download
requires a Developer ID certificate and Apple notarization outside this workflow.

`make source-zip` creates `kastan-0.11.20-source.zip` from the current Git `HEAD`. The archive has a top-level
`kastan-0.11.20/` directory and contains the tracked app sources, documentation, and lockfile for the Swift library dependency.
It intentionally excludes uncommitted changes, Git metadata, dependency caches, and build or distribution artifacts.
To keep the two downloads aligned, `make dist` requires a clean Git worktree before it creates either artifact.
The individual `make dmg` target can still package an app with local changes during development.

The app target is sandboxed and permits outgoing network connections for IDOS. Location access is requested only
when the user chooses Current location or Here, or searches with the localized location label. The first request
opens the localized macOS permission prompt, and the decision can later be changed in System Settings. Calendar files
and PDF attachments opened from an email draft are written to a temporary app directory before macOS opens them;
downloaded PDF and ICS files and downloaded email attachments can be written only to a location explicitly selected
by the user.

## Data Source

The app uses publicly reachable IDOS web endpoints and parses returned HTML. It is intended for occasional
personal searches and does not present IDOS data as a stable API or live vehicle tracking service.
