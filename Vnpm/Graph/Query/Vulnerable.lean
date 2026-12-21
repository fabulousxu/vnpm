import Vnpm.Graph.Query.Parser
import Vnpm.SemVer.Relations
import Vnpm.Audit.Bulk

namespace Vnpm.Graph.Query.Vulnerable

/-- Query uses the folder name (including aliases), not packageName. Unlike
    npm audit, it can include multiple installations of a local workspace. -/
def visible (n : Node) : Bool :=
  !n.isRoot && !n.location.startsWith "\x00" && !Package.Update.truthy (n.pkg.get "private")

def add (n : Node) (versions : Map (List String)) :=
  versions.insert n.name (n.version :: versions[n.name]?.getD [])

def fields (items : List Node) : Json.Fields :=
  let nodes := items.filter visible
  let groups := nodes.foldr add {}
  let names := Audit.Bulk.distinct {} (nodes.map Node.name)
  names.map fun name =>
    (name,Json.arr ((Audit.Bulk.distinct {} (groups[name]?.getD [])).map Json.str))

def payload (items : List Node) := Json.object (fields items)

def readError (object field : String) : Error :=
  ⟨"",s!"Cannot read properties of {object} (reading '{field}')"⟩

def parseRange (text : String) : Except Error SemVer.Range := do
  let some range := SemVer.Range.parse text |
    let tokens := (text.splitToList Char.isWhitespace).filter (!·.isEmpty)
    let bad := (tokens.find? (fun s => (SemVer.Range.parse s).isNone)).getD text
    throw ⟨"","Invalid comparator: " ++ bad⟩
  return range

def affected (version : String) (advisory : Json) : Except Error Bool := do
  if advisory == .null then throw (readError "null" "vulnerable_versions")
  let range ← match advisory.get? "vulnerable_versions" with
    | none => throw (readError "undefined" "trim")
    | some .null => throw (readError "null" "trim")
    | some (.str text) => parseRange text
    | _ => throw ⟨"","range.trim is not a function"⟩
  return range.intersects (← parseRange version)

def severity (c : Condition) (a : Json) :=
  c.severities.isEmpty || c.severities.contains "*" ||
    (a.get "severity").string?.any (c.severities.contains ·)

def matchCWEs (cwes : List String) (values : List Json) :=
  if cwes.contains "*" then !values.isEmpty
  else cwes.all (fun key => values.any (·.string? == some ("CWE-" ++ key)))

def accepts (a : Json) (c : Condition) : Except Error Bool := do
  if !severity c a then return false
  if c.cwes.isEmpty then return true
  let prop := if c.cwes.contains "*" then "length" else "includes"
  match a.get? "cwe" with
  | none => throw (readError "undefined" prop)
  | some .null => throw (readError "null" prop)
  | some (.arr values) => return matchCWEs c.cwes values
  | some (.str text) =>
    if c.cwes.contains "*" then return !text.isEmpty
    return c.cwes.all (fun key => text.contains ("CWE-" ++ key))
  | some _ =>
    if c.cwes.contains "*" then return false
    throw ⟨"","advisory.cwe.includes is not a function"⟩

def selected (version : String) (conditions : List Condition) (a : Json) : Except Error Bool := do
  unless ← affected version a do return false
  conditions.anyM (accepts a)

def inspect (data : Json) (n : Node) (conditions : List Condition) : Except Error (List Json) := do
  if data == .null then throw (readError "null" n.name)
  match data.get n.name with
  | .null => return []
  | .arr issues => issues.filterM (selected n.version conditions)
  | _ => throw ⟨"","advisories[item.name]?.filter is not a function"⟩

end Vnpm.Graph.Query.Vulnerable
