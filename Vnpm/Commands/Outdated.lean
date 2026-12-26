import Vnpm.Graph.Outdated
import Vnpm.Runtime.Registry
import Vnpm.Runtime.Trees
import Vnpm.Data.Terminal

namespace Vnpm.OutdatedCommand

open CLI Config Vnpm.Runtime Graph.Outdated

def home (row : Row) : String :=
  match row.homepage with
  | none | some .null => ""
  | some value => Inspect.asString value

def parseable (rows : List Row) (long : Bool) : String :=
  String.intercalate "\n" <| rows.map fun row =>
    let name := row.display ++ "@"
    let current := row.current.getD ""
    let fields := [row.path.getD "", name ++ row.wanted,
      if current.isEmpty then "MISSING" else name ++ current, name ++ row.latest, row.dependent]
    String.intercalate ":" (fields ++ if long then [row.kind, home row, row.dependedBy] else [])

def dependency (row : Row) (long : Bool) : Json := Id.run do
  let mut fields : Json.Fields := []
  if let some current := row.current then fields := [("current", .str current)]
  fields := fields ++ [("wanted", .str row.wanted), ("latest", .str row.latest), ("dependent", .str row.dependent)]
  if let some path := row.path then fields := fields ++ [("location", .str path)]
  if long then
    fields := fields ++ [("type", .str row.kind)]
    if let some page := row.homepage then fields := fields ++ [("homepage", page)]
    fields := fields ++ [("dependedByLocation", .str row.dependedBy)]
  return Json.object fields

def json (rows : List Row) (long : Bool) : Json :=
  rows.foldl (fun acc row =>
    let d := dependency row long
    let value := match acc.get? row.display with
      | none => d
      | some (.arr items) => .arr (items ++ [d])
      | some first => .arr [first, d]
    acc.set row.display value) (.obj [])

def width (text : String) := Utf16.length (Terminal.strip text)

def table (lines : List (List String)) : String :=
  let sizes := (lines.headD []).mapIdx fun i _ =>
    lines.foldl (fun n fields => max n (width (fields[i]?.getD ""))) 0
  String.intercalate "\n" <| lines.map fun fields =>
    let padded := fields.mapIdx fun i field =>
      let pad := Inspect.spaces (sizes[i]?.getD 0 - width field)
      if i >= 1 && i <= 3 then pad ++ field else field ++ pad
    (String.intercalate "  " padded).trimAsciiEnd.toString

def pretty (rows : List Row) (long color : Bool) : String := Id.run do
  if rows.isEmpty then return ""
  let blue := paint color "34" "39"
  let columns := ["Package", "Current", "Wanted", "Latest", "Location", "Depended by"] ++
    if long then ["Package Type", "Homepage", "Depended By Location"] else []
  let header := columns.map fun c => paint color "1" "22" (paint color "4" "24" c)
  let lines := rows.map fun row =>
    let name := paint color (if row.current == some row.wanted then "33" else "31") "39" row.display
    let dependent := (row.workspace.map blue).getD row.dependent
    [name, row.current.getD "MISSING", paint color "36" "39" row.wanted, blue row.latest,
      row.location.getD "-", dependent] ++ if long then [row.kind, blue (home row), row.dependedBy] else []
  return table (header :: lines)

def render (cfg : Layers) (rows : List Row) (stderr : String) : Result :=
  let long := cfg.flag "long"
  let body := if cfg.flag "json" then (json rows long).render "  "
    else if cfg.flag "parseable" then parseable rows long
    else pretty rows long cfg.stdoutColor
  {exitCode := if rows.isEmpty then 0 else 1, stdout := if body.isEmpty then "" else body ++ "\n", stderr}

def run (loaded : Loaded) (args : List String) : IO Result := do
  let cfg := loaded.config
  let project ← match ← projectTree loaded "outdated" false false false with
    | .ok p => pure p
    | .error err => return err
  let items ← match collect project.tree cfg args project.selected with
    | .ok values => pure values
    | .error err => return graphError cfg "outdated" project.tree.opts.root err
  if items.isEmpty then return render cfg [] ""
  let cl ← match ← HttpClient.client loaded "outdated" with
    | .error e => return commandError cfg e.code e.message
    | .ok cl => pure cl.preferOnline
  let now ← DiskCache.clock
  let mut notices := ""
  let mut rows := []
  -- Promise.all queues all initial reads before compact 404s can request
  -- full metadata. Keep the fallback queue small by retaining subjects only.
  let mut deferred := []
  for retry in [false, true] do
    let batch := if retry then deferred.reverse else items
    for item in batch do
      let result ← if retry then cl.packument item.target true else do
        let some packet ← cl.firstPackument item.target (cfg.flag "long") |
          deferred := item :: deferred
          continue
        pure packet
      match result with
      | .error e =>
        if e.status != some 403 && e.status != some 404 then
          return {e.result with stderr := notices ++ e.result.stderr}
      | .ok packet =>
        notices := notices ++ packet.notice
        let opts := Registry.ReleasePolicy.options cfg (packet.data.text "name") now cl.platform.node
        match compareVersions item packet.data opts with
        | .ok (some row) => rows := row :: rows
        | .ok none => pure ()
        | .error e =>
          if !["ETARGET", "E403", "E404"].contains e.code then
            let err := commandError cfg e.code e.message
            return {err with stderr := notices ++ err.stderr}
  return render cfg (sorted rows.reverse) notices

end Vnpm.OutdatedCommand
