import Vnpm.Registry.Pick
import Vnpm.Data.Inspect

namespace Vnpm.Registry.View

open Package.Update

def versions (data : Json) : List String :=
  let valid := data.fields.filterMap fun (raw, _) => (SemVer.parse raw).map (raw, ·)
  (valid.mergeSort (fun a b => SemVer.cmp a.2 b.2 != .gt)).map Prod.fst

def resolveTag (tags : Json) (raw tag : String) : String :=
  let key := if raw == "*" then tag else raw
  let value := tags.get key
  if truthy value then Inspect.asString value else key

def select (data : Json) (wanted : String) : Json.Fields :=
  let range := SemVer.Range.parse wanted true
  data.fields.filter (fun (v, _) => range.any (·.satisfies v))

structure Data where
  root : Json
  releases : Json.Fields
  deriving Repr

structure Missing where
  summary : String
  id : String
  deriving Repr

def prepare (doc : Json) (raw tag : String) (readme : Bool) : Except Missing Data := do
  let wanted := resolveTag (doc.get "dist-tags") raw tag
  let id := doc.text "_id" "undefined"
  let unpublished := (doc.get "time").get "unpublished"
  if truthy unpublished then throw ⟨"Unpublished on " ++ unpublished.text "time" "undefined", id⟩
  let data := doc.get "versions"
  let root := doc.set "versions" (.arr ((versions data).map .str))
  let root := if readme then root else root.erase "readme"
  let releases := select data wanted
  if releases.isEmpty && wanted != "latest" then
    throw ⟨"No match found for version " ++ wanted, id ++ "@" ++ wanted⟩
  return ⟨root, releases.map fun (v, m) => (v, if readme then m.erase "readme" else m)⟩

def person (name email url : String) : String :=
  name ++ (if email.isEmpty then "" else " <" ++ email ++ ">") ++
    (if url.isEmpty then "" else " (" ++ url ++ ")")

def cleanup (d : Json) : Json :=
  match d with
  | .arr xs => .arr (xs.map cleanup)
  | .obj pairs =>
    let n := pairs.length
    let mail := truthy (d.get "email")
    let site := truthy (d.get "url")
    if n <= 3 && truthy (d.get "name") && (n == 1 || (n == 3 && mail && site) ||
        (n == 2 && (mail || site)) || truthy (d.get "trustedPublisher")) then
      .str (person (Inspect.asString (d.get "name"))
        (if mail then Inspect.asString (d.get "email") else "")
        (if site then Inspect.asString (d.get "url") else ""))
    else d
  | v => v
termination_by sizeOf d
decreasing_by decreasing_tactic

abbrev Rows := List (String × Package.Query.Fields)

def project (data : Data) (args : List String) (json : Bool) : Except Package.Query.Error Rows := do
  let mut rows := []
  for (_, manifest) in data.releases do
    let combined := Json.object (data.root.fields ++ manifest.fields)
    let fields ← if args.isEmpty then
        pure (some (combined.fields.map fun (k, v) => (k, some v)))
      else do
        let groups ← args.mapM fun k => Package.Query.readPath? k (!json) combined "" (Package.Query.parse k)
        let matches' := groups.filterMap id
        pure (if matches'.isEmpty then none else some (Package.Query.merge matches'))
    let some fields := fields | continue
    let ver := manifest.text "version" "undefined"
    rows := (ver, fields.map fun (k, v) => (k, v.map cleanup)) :: rows
  return rows.reverse

def jsonResult (rows : Rows) : Option Json := do
  let (_, first) :: _ := rows | none
  let values := match first with
    | [(key, _)] => rows.map fun (_, fields) => (fields.lookup key).join.getD .null
    | _ => rows.map fun (_, fields) => Package.Query.asJson fields
  if let [.arr xs] := values then return .arr xs
  return .arr values

def text (rows : Rows) (name : String) (color : Bool) : String := Id.run do
  let includeVersions := rows.length > 1
  let mut includeFields := false
  let mut lines := #[]
  for (v, fields) in rows do
    includeFields := includeFields || fields.length > 1
    for (f, d) in fields do
      let label := if includeVersions then name ++ "@" ++ v ++ " " else ""
      let key := if includeFields && !f.isEmpty then f ++ " = " else ""
      let value := match d with
        | some (.str s) => if !includeVersions && !includeFields then s else Inspect.value d color
        | _ => Inspect.value d color
      lines := lines.push (label ++ key ++ value)
  return (String.intercalate "\n" lines.toList).trimAscii.toString

end Vnpm.Registry.View
