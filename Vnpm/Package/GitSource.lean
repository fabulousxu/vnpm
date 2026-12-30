import Vnpm.Registry.Pick
import Vnpm.Archive.Tar
import Vnpm.Package.Normalize
import Vnpm.Package.GitHosted

namespace Vnpm.Package.GitSource

open Spec

def validId (s : String) : Bool :=
  (s.length == 40 || s.length == 64) &&
    s.toList.all (fun c => c.isDigit || ('a' ≤ c && c ≤ 'f'))

structure Id where
  text : String
  valid : validId text = true
  deriving Repr

def id? (s : String) : Option Id :=
  if ok : validId s then some ⟨s, ok⟩ else none

def safeRef (ref : String) : Bool :=
  !ref.isEmpty && !ref.startsWith "-" && !ref.contains ".." && !ref.contains "@{" &&
    ref.toList.all (fun c => c.toNat > 32 && c.toNat != 127 && !"\\:?*[".contains c)

/-- A local Git URL is an explicit absolute path. Do not reinterpret a
    hostname as a relative path or dispatch it to a remote helper. -/
def localRepo (git : Git) : Option String := do
  let url ← git.fetch
  guard (url.startsWith "file:///" && !url.contains '?')
  let path ← Uri.decode (url.drop 7).toString
  guard (path.startsWith "/" && !path.startsWith "//" && !path.contains '\x00')
  return path

/-- npm-package-arg prefixes the selector with a slash. Strip only the
    outer separators when preserving the selector's authorization identity. -/
def rawFolder (attrs : GitAttributes) : String :=
  (((attrs.subdir.getD "").dropWhile (· == '/')).dropEndWhile (· == '/')).toString

/-- The strict spelling used for authorization and for script-enabled jobs. -/
def folder (attrs : GitAttributes) : Option String := do
  let value := rawFolder attrs
  if value.isEmpty then return ""
  let parts := value.splitOn "/"
  guard (Archive.safePath parts && !parts.any (fun s => s.toLower == ".git"))
  return value

/-- In an isolated local checkout, repeated separators and single dots
    select the same tree. Never resolve a parent or enter Git metadata. -/
def checkoutParts (attrs : GitAttributes) : List String :=
  ((attrs.subdir.getD "").splitOn "/").filter fun s => !s.isEmpty && s != "."

def lookupFolder (g : Git) (ignoreScripts : Bool) : Option String := do
  if ignoreScripts && (localRepo g).isSome then
    let parts := checkoutParts g.attrs
    guard (parts.all fun s => Archive.safePart s && s.toLower != ".git")
    return String.intercalate "/" parts
  folder g.attrs

def resolved (g : Git) (sha : Id) : String :=
  let fixed := g.attrs.commit == some sha.text
  match g.hosted with
  | some h => GitHosted.pinned h sha.text fixed
  | none => if fixed then g.save else ((g.save.splitOn "#").headD "") ++ "#" ++ sha.text

/-- An explicit revision (including HEAD) or version range binds the
    installation to the chosen package directory. The bare #path: form
    retains npm's public-address behavior. Authorization stays separate. -/
def bindDirectory (attrs : GitAttributes) : Bool :=
  !((rawFolder attrs).isEmpty) &&
    (attrs.commit.any (!·.isEmpty) || attrs.range.any (!·.isEmpty))

/-- The identity used for script authorization must retain the directory
    selected during lookup, even if the public resolution loses it. -/
def scopedAddress (g : Git) (id : Id) (subdir : String) : String :=
  let fixed := resolved g id
  if g.attrs.commit == some id.text || subdir.isEmpty then fixed
  else fixed ++ "::path:" ++ subdir

structure Ref where
  name : String
  sha : String
  deriving Repr

def readRef (line : String) : Option Ref := do
  let [hash, name] := line.splitOn " " | none
  guard (validId hash && !name.isEmpty)
  return ⟨name, hash⟩

private def versionTail (text : String) : Option String := do
  let first := text.takeWhile Char.isDigit
  guard (!first.isEmpty)
  let rest := text.drop first.toString.length
  guard (rest.startsWith ".")
  let second := (rest.drop 1).takeWhile Char.isDigit
  guard (!second.isEmpty)
  let rest := rest.drop (1 + second.toString.length)
  guard (rest.startsWith ".")
  let last := (rest.drop 1).takeWhile Char.isDigit
  guard (!last.isEmpty)
  let suffix := rest.drop (1 + last.toString.length)
  guard (suffix.isEmpty || ((suffix.startsWith "+" || suffix.startsWith "-") && suffix.toString.length > 1))
  -- Like the unanchored leading digit run in @npmcli/git, a syntactic
  -- match ends the search even when semver rejects it.
  return text

private def findVersion : List Char → Option String
  | [] => none
  | c :: cs =>
    let matched := if c.isDigit then versionTail (String.ofList (c :: cs)) else none
    match matched with
    | some v => SemVer.clean v true
    | none => findVersion cs

def version (tag : String) : Option String := findVersion tag.toList

/-- @npmcli/git assigns both the raw spelling and this shorter name
    in advertisement order. An annotated tag refers to the peeled commit. -/
def shortName (raw : String) : String :=
  if raw.startsWith "refs/tags/" then (raw.drop 10).toString
  else if raw.startsWith "refs/heads/" then (raw.drop 11).toString
  else if raw.startsWith "refs/pull/" then
    let pull := (raw.drop 5).toString
    if pull.endsWith "/head" then (pull.dropEnd 5).toString else pull
  else raw

abbrev RefIndex := Std.HashMap String String

def register (raw acc : RefIndex) (r : Ref) : RefIndex :=
  if r.name.endsWith "^{}" then acc
  else
    let sha := raw[r.name ++ "^{}"]?.getD r.sha
    (acc.insert (shortName r.name) sha).insert r.name sha

def indexRefs (entries : List Ref) : RefIndex :=
  let raw := Std.HashMap.ofList (entries.map fun r => (r.name, r.sha))
  entries.foldl (register raw) {}

/-- Only a version whose commit matches latest or HEAD may supply a
    distribution tag. An explicit latest suppresses the HEAD fallback. -/
def distTags (index : RefIndex) (versions : Json) : Json := _root_.Id.run do
  let mut tags := Json.obj []
  let latest := index["latest"]?
  for (v, data) in versions.fields do
    let sha := some (data.text "sha")
    if latest == sha then tags := tags.set "latest" (.str v)
    else if sha == index["HEAD"]? then
      tags := tags.set "HEAD" (.str v)
      if latest.isNone then tags := tags.set "latest" (.str v)
  return tags

/-- Build the version and tag fields consumed by npm-pick-manifest from
    git show-ref --head --dereference, peeling annotated tags. -/
def catalog (entries : List Ref) (name : Option String) : Json := _root_.Id.run do
  let byName := indexRefs entries
  let mut versions := Json.obj []
  for r in entries do
    if !r.name.startsWith "refs/tags/" || r.name.endsWith "^{}" then continue
    let some v := version (r.name.drop 10).toString | continue
    let sha := byName[r.name]?.getD r.sha
    versions := versions.set v (.obj [("sha", .str sha)])
  let tags := distTags byName versions
  return (Json.obj [("versions", versions), ("dist-tags", tags)]).assign "name" (name.map Json.str)

def requested (g : Git) (name : Option String) (entries : List Ref) (opts : Registry.Pick.Options) :
    Except Registry.Pick.Error String := do
  if let some range := g.attrs.range.filter (!·.isEmpty) then
    let chosen ← Registry.Pick.pick (catalog entries name) range opts
    return chosen.text "sha"
  return (g.attrs.commit.filter (!·.isEmpty)).getD "HEAD"

def verify (requested : String) (sha : Id) : Bool :=
  !validId requested || requested == sha.text

/-- pacote treats 40–64 lowercase hex digits as a declared commit, even
    when the repository advertises a branch or tag with the same name.
    This is wider than the two admissible widths of actual object IDs. -/
def declaredCommit (attrs : GitAttributes) : Option String := do
  let ref ← attrs.commit
  guard (attrs.range.isNone && 40 ≤ ref.length && ref.length ≤ 64 &&
    ref.toList.all (fun c => c.isDigit || ('a' ≤ c && c ≤ 'f')))
  return ref

/-- Tags follow branches in the advertisement and overwrite their short
    names. Resolve only an exact match, never a prefix such as NAME/work. -/
def declaredRef (claim : String) (names : List String) : String :=
  let tag := "refs/tags/" ++ claim
  let branch := "refs/heads/" ++ claim
  if names.contains tag then tag else if names.contains branch then branch else claim

def confirmCommit (claim : String) (actual : Id) : Except String Id :=
  if claim == actual.text then .ok actual
  else .error s!"Commit mismatch: expected SHA {claim} and cloned HEAD {actual.text}"

def manifest (g : Git) (sha : Id) (pkg : Json) : Json :=
  (pkg.set "_resolved" (.str (resolved g sha))).set "_from" (.str (GitHosted.fromSpec g))

def document (tag : String) (pkg : Json) : Json :=
  let version := pkg.text "version" "undefined"
  let tags := Json.obj ((pkg.get? "version").toList.map (tag, ·))
  let dist := Json.obj [("tarball", .str ("file:" ++ pkg.text "_resolved")), ("integrity", .null)]
  Json.obj [("name", pkg.get "name"), ("dist-tags", tags), ("versions", .obj [(version, pkg.set "dist" dist)])]

end Vnpm.Package.GitSource
