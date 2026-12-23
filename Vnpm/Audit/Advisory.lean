import Vnpm.Audit.Survey
import Vnpm.Cache.Index
import Vnpm.Audit.Report
import Vnpm.Package.Update
import Vnpm.Data.Object

namespace Vnpm.Audit

open SemVer

/-- The data needed from an underlying advisory when considering a dependent. -/
structure Exposure where
  name : String
  range : Option Range
  safe : List Version
  deriving Inhabited

namespace Exposure

def unavoidable (x : Exposure) (r : Range) := !x.safe.any r.test

def applies (x : Exposure) (bundled : Bool) (spec : Option String) : Bool :=
  match spec with
  | none => false
  | some text => match Ranges.parse text with
    | none => true
    | some wanted =>
      if bundled then x.range.any (wanted.intersects ·) else x.unavoidable wanted

def declaration (doc : Json) (name : String) : Option String :=
  ["dependencies","optionalDependencies","peerDependencies"].findSome? fun k =>
    ((doc.get k).get name).string?

def request (name : String) (doc : Json) (fallback : Option String) : Bool × Option String :=
  let bundled := (doc.get "bundleDependencies").items.contains (.str name)
  let spec := fallback.filter (!·.isEmpty) <|> declaration doc name
  (bundled, spec)

end Exposure

structure Policy where
  declared : Option Range
  parent : Option Exposure
  releases : Std.HashMap String Json
  decisions : Std.HashMap (Bool × Option String) Bool := {}
  deriving Inhabited

namespace Policy

abbrev Key := Bool × Option String
abbrev Decisions := Std.HashMap Key Bool

def insert (x : Exposure) (memo : Decisions) (row : String × Json) :=
  let k := Exposure.request x.name row.2 none
  if memo.contains k then memo else memo.insert k (x.applies k.1 k.2)

/-- A single dependency request may be shared across many releases. -/
def compile (declared : Option Range) (parent : Option Exposure) (pack : Json) : Policy :=
  let releases := (pack.get "versions").fields
  let memo := parent.map (fun x => releases.foldl (insert x) ({} : Decisions))
  ⟨declared,parent,Std.HashMap.ofList releases,memo.getD {}⟩

def check (p : Policy) (fallback : Option String) (v : String) : Bool :=
  match p.parent with
  | none => Ranges.matchesVersion p.declared v
  | some x =>
    let k := Exposure.request x.name (p.releases[v]?.getD .null) fallback
    match p.decisions[k]? with
    | some b => b
    | none => x.applies k.1 k.2

end Policy

structure Advisory where
  id : String
  name : String
  dependency : String
  header : Json
  details : Json.Fields
  range? : Option String
  versions : List String
  vulnerable : List String
  updated : Bool
  policy : Policy
  marks : Survey.Marks
  deriving Inhabited

namespace Advisory

def identity (name : String) (source : Json) :=
  (Json.arr [.str name, source.get "id"]).render

def cacheKey (name id : String) := "security-advisory:" ++ name ++ ":" ++ id

def entry (key text integrity : String) (time : Int) : Cache.Entry :=
  {key,integrity,time,size := some (Utf16.length text)}

def indirect (a : Advisory) := a.dependency != a.name

def range (a : Advisory) := a.range?.getD ""

def severity (a : Advisory) := (Severity.parse (a.header.text "severity")).getD .high

def pieces (a : Advisory) :=
  a.details ++ [("range",a.range?.map Json.str |>.getD .null)]

def via (a : Advisory) : Json :=
  if a.indirect then .str a.dependency else .obj (a.header.fields ++ a.pieces)

def json (a : Advisory) : Json :=
  .obj (a.header.fields ++ [("versions",.arr (a.versions.map Json.str)),
    ("vulnerableVersions",.arr (a.vulnerable.map Json.str))] ++ a.pieces ++ [("id",.str a.id)])

def test (a : Advisory) (v : String) (spec : Option String := none) :=
  a.marks.answer v (a.policy.check spec)

def remember (a : Advisory) (v : String) (spec : Option String) :=
  {a with marks := a.marks.record v (a.test v spec)}

/-- Installed versions and fallback edge specs can be absent from the packument.
    Only releases actually present in the registry can supply an alternative. -/
def exposure (a : Advisory) : Exposure :=
  { name := a.name, range := Ranges.parse a.range
    safe := (a.versions.filter (!a.test ·)).filterMap (SemVer.parse · true) }

def field (doc : Json) (k : String) : Json.Fields := (doc.get? k).toList.map (k,·)

def nonempty (v fallback : String) := if v.isEmpty then fallback else v

def heading (name dep : String) (source : Json) : Json :=
  let title := if name == dep then field source "title" ++ field source "url"
    else [("title",.str ("Depends on vulnerable versions of " ++ dep)),("url",.null)]
  .obj ((source.get? "id").toList.map ("source",·) ++
    [("name",.str name),("dependency",.str dep)] ++ title ++
    [("severity",.str (nonempty (source.text "severity") "high"))])

def keys (j : Json) (k : String) := (j.get k).items.filterMap Json.string?

def accept (name id : String) (pack cache : Json) : Except String Unit :=
  if !cache.fields.isEmpty && cache.text "id" != id then
    .error "loading from incorrect cache entry"
  else if pack.text "name" != name then .error "loading from incorrect packument"
  else .ok ()

structure CalculationError where
  message : String
  updated : Bool := false

/-- Dependent calculations consume the releases allowed by the previous
    policy and whether the previous row changed. The live API can pass
    these facts without serializing an entire chain of source documents. -/
def compute (name id : String) (source pack : Json) (child : Option (Exposure × Bool))
    (cached : Json := .obj []) : Except CalculationError Advisory := do
  (accept name id pack cached).mapError (fun message => {message})
  let dep := nonempty (source.text "name") name
  let direct := name == dep
  if !direct && child.isNone then throw {message := "Missing source advisory"}
  let declared := if direct then some (nonempty (source.text "vulnerable_versions") "*") else none
  let head := heading name dep source
  let details := field source "cwe" ++ field source "cvss"
  -- A cache hit must still refer to the current source and descriptive fields.
  let reusable := (!direct || declared == (cached.get "range").string?) &&
    (head.fields ++ details).all (fun (k,v) => cached.get? k == some v)
  let previous := if reusable then cached else .obj []
  let origin := (pack.get "versions").fields.map Prod.fst
  let old := keys previous "versions"
  let kept := Std.HashSet.ofList origin
  let known := Std.HashSet.ofList old
  let added := origin.filter (!known.contains ·)
  let removed := old.any (!kept.contains ·)
  let versions := Ranges.order ((old.filter kept.contains) ++ added)
  let unchanged := if direct then reusable else !child.any Prod.snd
  let updated := !unchanged || !added.isEmpty || removed
  let previousHits := if unchanged then (keys previous "vulnerableVersions").filter
    (fun v => !known.contains v || kept.contains v) else []
  let policy := Policy.compile (declared.bind Ranges.parse)
    (if direct then none else child.map Prod.fst) pack
  if versions.length > 1 then
    if let some invalid := versions.find? (fun v => (SemVer.parse v true).isNone) then
      throw {message := "Invalid Version: " ++ invalid}
  let marks ← (Survey.run (policy.check none) (if unchanged then added else versions) previousHits).mapError
    (fun message => {message,updated})
  let vulnerable := Ranges.order marks.affected.toList
  let range? := if direct then declared else if updated then some (Ranges.calculate versions vulnerable)
    else (previous.get "range").string?
  return {id,name,dependency := dep,header := head,details,range?,versions,vulnerable,
          updated,policy,marks}

def load (name id : String) (source pack : Json) (child : Option Advisory := none)
    (cached : Json := .obj []) : Except String Advisory :=
  (compute name id source pack (child.map (fun a => (a.exposure,a.updated))) cached).mapError
    CalculationError.message

def derive (name id : String) (child : Advisory) (pack : Json)
    (cached : Json := .obj []) : Except String Advisory :=
  load name id child.json pack (some child) cached

end Advisory

end Vnpm.Audit
