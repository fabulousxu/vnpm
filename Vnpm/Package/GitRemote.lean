import Vnpm.Package.GitSource

namespace Vnpm.Package.GitRemote

/-- The spelling in the URL also selects the only transport allowed in the child. -/
inductive Protocol
  | git | http | https | ssh | scp
  deriving Repr, BEq, DecidableEq

def Protocol.name : Protocol → String
  | .git => "git"
  | .http => "http"
  | .https => "https"
  | .ssh | .scp => "ssh"

def Protocol.shell (p : Protocol) := p == .ssh || p == .scp

structure Endpoint where
  transport : Protocol
  authority : String
  path : String
  deriving Repr, BEq

def Endpoint.origin (u : Endpoint) := u.transport.name ++ "://" ++ u.authority
def Endpoint.url (u : Endpoint) :=
  if u.transport == .scp then u.authority ++ ":" ++ u.path else u.origin ++ "/" ++ u.path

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
def publicAddress (u : Endpoint) : Bool :=
  authority u.authority && Archive.safePath (u.path.splitOn "/") &&
    u.path.toList.all (fun c => c.isAlphanum || "-_+./~".contains c) &&
    u.url.toList.all (fun c => c.toNat > 32 && c.toNat < 127 && !"@%?#\\".contains c)

def sshAuthority (raw : String) : Bool :=
  match raw.splitOn "@" with
  | [host] => authority host
  | [user,host] => !user.isEmpty && !user.startsWith "-" &&
      user.toList.all (fun c => c.isAlphanum || "._-".contains c) && authority host
  | _ => false

/-- SSH keeps the optional login, never a password. Scp paths are
    relative to the remote user's directory and remain relative. -/
def sshAddress (u : Endpoint) :=
  sshAuthority u.authority && Archive.safePath (u.path.splitOn "/") &&
    !u.path.startsWith "-" && u.path.toList.all (fun c => c.isAlphanum || "-_+./~".contains c) &&
    u.url.toList.all (fun c => c.toNat > 32 && c.toNat < 127 && !"%?#\\".contains c)

def admissible (u : Endpoint) :=
  if u.transport.shell then sshAddress u else publicAddress u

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

private def sshCandidate (raw : String) : Option Endpoint := do
  if raw.startsWith "ssh://" then
    let host :: parts := (raw.drop 6).toString.splitOn "/" | none
    return ⟨.ssh,host,String.intercalate "/" parts⟩
  let [host,path] := raw.splitOn ":" | none
  return ⟨.scp,host,path⟩

/-- Keep SSH and scp syntax out of ordinary public URL parsing.
    Only an explicit Git-over-SSH request can select that family. -/
def parseWith (shell : Bool) (raw : String) : Option Endpoint := do
  let u ← if shell then sshCandidate raw else candidate raw
  guard (u.transport.shell == shell && admissible u && raw == u.url)
  return u

def parse := parseWith false

inductive Route
  | localStore (dir : String)
  | fetch (endpoint : Endpoint)
  deriving Repr, BEq

inductive Denial
  | unsupported | offline
  deriving Repr, BEq

def route (offline : Bool) (g : Spec.Git) (shell := false) : Except Denial Route :=
  match GitSource.localRepo g with
  | some dir => .ok (.localStore dir)
  | none =>
    match g.fetch.bind (parseWith shell) with
    | none => .error .unsupported
    | some u => if offline then .error .offline else .ok (.fetch u)

def explicitSSH (g : Spec.Git) :=
  g.hosted.isNone && g.save.toLower.startsWith "git+ssh://"

def repositoryRoute (offline : Bool) (g : Spec.Git) :=
  route offline g (explicitSSH g)

/-- Match @npmcli/git's host defaults. Never decide this from a path,
    repository name or suffix match on a user-selected server. -/
def shallowHosts := ["github.com","gist.github.com","gitlab.com","bitbucket.com","bitbucket.org"]

def defaultShallow (g : Spec.Git) : Bool :=
  match repositoryRoute false (GitHosted.transport g) with
  | .ok (.fetch u) => shallowHosts.contains u.authority
  | _ => false

/-- Git invokes this fixed command with its own SSH operands. The
    known-hosts path is expanded by OpenSSH, not by a shell. Ignore
    local Git and SSH command configuration and do not load key files. -/
def sshCommand :=
  "/usr/bin/ssh -F /dev/null -T -a -x -oBatchMode=yes -oStrictHostKeyChecking=yes " ++
  "-oClearAllForwardings=yes -oUpdateHostKeys=no -oGlobalKnownHostsFile=/dev/null " ++
  "'-oUserKnownHostsFile=${VNPM_SSH_HOME}/.ssh/known_hosts' -oIdentityFile=none " ++
  "-oPreferredAuthentications=publickey"

def sshEnvironment (home : String) (agent : Option String) : Option (List (String × String)) := do
  guard (home.startsWith "/" && !home.contains '\x00' && !home.contains '\n' && !home.contains '\r')
  let socket ← agent
  guard (socket.startsWith "/" && !socket.contains '\x00')
  return [("GIT_SSH_VARIANT","ssh"), ("GIT_SSH_COMMAND",sshCommand), ("VNPM_SSH_HOME",home),
    ("SSH_AUTH_SOCK",socket)]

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

/-- A library cache transaction can retain a previously selected object.
    Discovery hints never replace the checked commit. Only the relevant
    transport receives the CA path or the SSH agent. -/
structure Inspection where
  commit : GitSource.Id
  hint : Clone
  sourceHint : Clone
  shallow : Bool
  delays : List Nat
  limit : Option Nat
  agent : Option String := none
  ca : Option String := none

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

/-- Re-reading a manifest uses its original selector. The final archive
    lookup uses the full commit. Abbreviations and revision expressions
    may therefore need a mirror before the final, narrower clone. -/
def sourceDiscovery (refs : List Ref) (g : Spec.Git) (id : GitSource.Id) : Clone :=
  let range := g.attrs.range.isSome
  let wanted := if range then id.text else (g.attrs.commit.filter (!·.isEmpty)).getD "HEAD"
  discovery refs wanted range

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
