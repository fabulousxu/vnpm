import Vnpm.Config.Edit
import Vnpm.Config.Display

namespace Vnpm.Config.Auth

open Edit

/-- npm scopes credentials to the registry URL's directory, without userinfo,
    query or fragment. Fail closed when no authority is available. -/
def scope? (registry : String) : Option String := do
  let url ← url? registry
  let _ :: parts := url.splitOn "://" | none
  guard (!parts.isEmpty)
  let path := ((String.intercalate "://" parts).takeWhile fun c => c != '?' && c != '#').toString
  let authority :: dirs := path.splitOn "/" | none
  let host ← (authority.splitOn "@").getLast?
  guard (!host.isEmpty)
  let mut segments := []
  for dir in dirs.dropLast do
    if dir == ".." then segments := segments.tail
    else if dir != "." then segments := dir :: segments
  return "//" ++ host ++ "/" ++ String.join (segments.reverse.map (· ++ "/"))

structure Problem where
  location : Location
  key : String
  destination : Option String
  deriving BEq, Repr

def explain (layer key : String) (destination : Option String) : String :=
  match destination with
  | some next => s!"`{key}` must be renamed to `{next}` in {layer} config"
  | none => s!"`{key}` is not allowed in {layer} config"

def Problem.describe (p : Problem) : String :=
  explain p.location.source.label p.key p.destination

def Problem.summary (p : Problem) : String :=
  let layer := p.location.source.label
  match p.destination with
  | some key => s!"~ `{p.key}` renamed to `{key}` in {layer} config"
  | none => s!"- `{p.key}` deleted from {layer} config"

def diagnostic (lines : List String) : String :=
  "Invalid auth configuration found: " ++ String.intercalate ", " lines ++
    "\nPlease run `npm config fix` to repair your configuration.`"

def invalidMessage (issues : List Problem) : String := diagnostic (issues.map Problem.describe)

def summary (issues : List Problem) : String :=
  "The following configuration problems have been repaired:\n\n" ++
    String.intercalate "\n" (issues.map Problem.summary)

def locations : List Location := [.global, .user, .project]

private def present (cfg : Layers) (loc : Location) (key : String) : Bool :=
  match cfg.read loc.source key with
  | none | some .null | some (.text "") | some (.flag false) => false
  | _ => true

def paired (key : String) : Option String :=
  match key with
  | "username" => some "_password"
  | "_password" => some "username"
  | "keyfile" => some "certfile"
  | "certfile" => some "keyfile"
  | _ => none

def obsolete := ["_authtoken", "-authtoken"]
def fields := ["_auth", "_authToken", "username", "_password", "email", "certfile", "keyfile"]

def inspect (loc : Location) (scope key : String) (found partner : Bool) : Option Problem :=
  if !found then none else
    let drop := obsolete.contains key || ((paired key).isSome && !partner)
    some ⟨loc,key,if drop then none else some (scope ++ ":" ++ key)⟩

def problems (cfg : Layers) (scope : String) : List Problem :=
  locations.flatMap fun loc =>
    let existsInFile := present cfg loc
    (obsolete ++ fields).filterMap fun key =>
      inspect loc scope key (existsInFile key) ((paired key).all existsInFile)

def selected (cfg : Layers) (issues : List Problem) : List Problem :=
  if (cfg.find "location").any (·.1 != .defaults) then
    issues.filter fun p => p.location.source.label == cfg.string "location"
  else issues

/-- A value already scoped in any source wins. Reserve new destinations in
    repair order so a later file cannot replace an earlier migration. -/
def migrate (entries : Json.Fields) (p : Problem) (taken : List String) (fallback : Json) :
    Json.Fields :=
  let next := match p.destination with
    | none => entries
    | some target =>
      if taken.contains target || (entries.lookup target).isSome then entries
      else Json.put target ((entries.lookup p.key).getD fallback) entries
  remove next [p.key]

structure Change where
  location : Location
  doc : Ini.Document
  deriving BEq, Repr

def repair (cfg : Layers) (issues : List Problem) : List Change := Id.run do
  let mut changes := []
  let mut taken := priority.flatMap fun src => (cfg.atSource src).keys
  for loc in locations do
    let edits := issues.filter (·.location == loc)
    if edits.isEmpty then continue
    let layer := cfg.atSource loc.source
    let doc := Ini.decode (layer.raw.getD "")
    let mut entries := doc.entries
    for p in edits do
      let fallback := ((cfg.read loc.source p.key).getD .null).json
      entries := migrate entries p taken fallback
      if let some target := p.destination then taken := target :: taken
    changes := { location := loc, doc := { doc with entries } : Change } :: changes
  return changes.reverse

end Vnpm.Config.Auth
