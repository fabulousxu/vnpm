import Vnpm.Package.GitSource

namespace Vnpm.Package.GitRemote

/-- The spelling in the URL also selects the only transport allowed in the child. -/
inductive Protocol
  | git | http | https
  deriving Repr, BEq, DecidableEq

def Protocol.name : Protocol → String
  | .git => "git"
  | .http => "http"
  | .https => "https"

structure Endpoint where
  transport : Protocol
  authority : String
  path : String
  deriving Repr, BEq

def Endpoint.origin (u : Endpoint) := u.transport.name ++ "://" ++ u.authority
def Endpoint.url (u : Endpoint) := u.origin ++ "/" ++ u.path

def port (raw : String) : Bool :=
  raw.length ≤ 5 && raw.toNat?.any (fun n => 0 < n && n ≤ 65535)

def dns (host : String) : Bool :=
  !host.isEmpty && !host.startsWith "-" && !host.contains ".." &&
    host.toList.all (fun c => c.isAlphanum || ".-_".contains c)

def authority (raw : String) : Bool :=
  if raw.startsWith "[" then
    match (raw.drop 1).toString.splitOn "]" with
    | [host, rest] =>
      host.contains ':' && host.toList.all (fun c => c.isDigit || "abcdefABCDEF.:".contains c) &&
        (rest.isEmpty || (rest.startsWith ":" && port (rest.drop 1).toString))
    | _ => false
  else
    match raw.splitOn ":" with
    | [host] => dns host
    | [host, p] => dns host && port p
    | _ => false

/-- Avoid parsing a different authority, userinfo, query or remote helper
    in Git. In particular, no percent-decoding happens after this check. -/
def admissible (u : Endpoint) : Bool :=
  authority u.authority && Archive.safePath (u.path.splitOn "/") &&
    u.path.toList.all (fun c => c.isAlphanum || "-_+./~".contains c) &&
    u.url.toList.all (fun c => c.toNat > 32 && c.toNat < 127 && !"@%?#\\".contains c)

private def candidate (raw : String) : Option Endpoint := do
  let [scheme, rest] := raw.splitOn "://" | none
  let transport ← match scheme with
    | "git" => some Protocol.git
    | "http" => some .http
    | "https" => some .https
    | _ => none
  let host :: parts := rest.splitOn "/" | none
  let u := {transport, authority := host, path := String.intercalate "/" parts : Endpoint}
  return u

def parse (raw : String) : Option Endpoint := do
  let u ← candidate raw
  guard (admissible u && raw == u.url)
  return u

inductive Route
  | localStore (dir : String)
  | fetch (endpoint : Endpoint)
  deriving Repr, BEq

inductive Denial
  | unsupported | offline
  deriving Repr, BEq

def route (offline : Bool) (g : Spec.Git) : Except Denial Route :=
  match GitSource.localRepo g with
  | some dir => .ok (.localStore dir)
  | none =>
    match g.fetch.bind parse with
    | none => .error .unsupported
    | some u => if offline then .error .offline else .ok (.fetch u)

/-- No checkout, no template hooks or implicit submodule fetches. Use a
    fresh working directory. The fixed target is relative to that directory. -/
private def common : Array String :=
  #["--no-optional-locks", "--no-replace-objects", "--no-pager",
    "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null",
    "-c", "credential.helper=", "-c", "http.followRedirects=false",
    "-c", "http.sslVerify=true", "-c", "fetch.fsckObjects=true", "-c", "maintenance.auto=false"]

inductive Clone
  | mirror | bare | branch (ref : String)
  deriving Repr, BEq

/-- A branch hint only affects discovery. No worktree is created, even
    when the caller has selected the default branch or a tag. -/
def depth : Clone → Bool
  | .mirror => false
  | .bare => true
  | .branch ref => GitSource.safeRef ref

def args (u : Endpoint) (hint : Clone := .mirror) (shallow := false) : Array String :=
  let mode := match hint with
    | .mirror => #["--mirror"]
    | .bare => #["--bare"]
    | .branch ref => if GitSource.safeRef ref then #["--bare","--branch=" ++ ref] else #["--mirror"]
  let limit := if shallow && depth hint then #["--depth=1"] else #[]
  common ++ #["clone"] ++ mode ++ limit ++ #["--no-local","--no-recurse-submodules","--template=","--",u.url,"store"]

def listArgs (u : Endpoint) : Array String := common ++ #["ls-remote", "--", u.url]

open GitSource

def references (raw : String) : Option (List Ref) := do
  let rows := (raw.splitOn "\n").filter (!·.isEmpty)
  rows.mapM fun row => readRef (row.replace "\t" " ")

/-- Pin advertised branches and tags to the ID observed before fetching.
    Leave expressions like HEAD~1 to Git's object lookup. -/
def announced (refs : List Ref) (ref : String) : String :=
  (indexRefs refs)[ref]?.getD ref

def pin (refs : List Ref) (ref : String) : String :=
  if validId ref then ref else announced refs ref

/-- Prefer a directly requested branch/tag, a version tag for a range,
    or the first name of the object in the provider's advertisement.
    An unadvertised revision expression still requires a mirror. -/
def discovery (refs : List Ref) (wanted : String) (range : Bool) : Clone := _root_.Id.run do
  let sha := pin refs wanted
  if !validId sha then return .mirror
  let index := Std.HashMap.ofList (refs.map fun r => (r.name,r.sha))
  if index["HEAD"]? == some sha then return .bare
  for r in refs do
    let tag := r.name.startsWith "refs/tags/"
    if (!tag && !r.name.startsWith "refs/heads/") || r.name.endsWith "^{}" then continue
    let short := (r.name.drop (if tag then 10 else 11)).toString
    if !safeRef short then continue
    if range then
      if !tag || (version short).isNone then continue
    else if !validId wanted && r.name != wanted && short != wanted then continue
    if index[r.name ++ "^{}"]?.getD r.sha == sha then return .branch short
  return .mirror

abbrev Cache := List (String × Nat × String)

/-- Scoped to a single client. A cache hit does not extend its lifetime. -/
def fresh (cache : Cache) (u : Endpoint) (now : Nat) : Option (Nat × String) := do
  let (stamp, raw) ← cache.lookup u.url
  guard (stamp ≤ now && now - stamp < 300000)
  return (stamp, raw)

def lookup (cache : Cache) (u : Endpoint) (now : Nat) : Option String :=
  (fresh cache u now).map Prod.snd

def insert (cache : Cache) (u : Endpoint) (now : Nat) (raw : String) : Cache :=
  (u.url, now, raw) :: ((cache.filter (·.1 != u.url)).take 99)

/-- Promote hits without renewing the TTL. Remove an expired entry before
    a new transfer, even if the transfer never succeeds. -/
def access (cache : Cache) (u : Endpoint) (now : Nat) : Option String × Cache :=
  match fresh cache u now with
  | some (stamp, raw) => (some raw, insert cache u stamp raw)
  | none => (none, cache.filter (·.1 != u.url))

end Vnpm.Package.GitRemote
