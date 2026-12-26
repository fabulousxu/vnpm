import Vnpm.CLI.Trace
import Vnpm.Registry.Proxy
import Vnpm.SemVer.RangeParse
import Vnpm.Package.Update

namespace Vnpm.Doctor

inductive Check
  | ping | npm | node | registry | git | bin
  | cachePermission | localModules | globalModules | localBin | globalBin | verify
  deriving Repr, BEq, DecidableEq, Inhabited

def checks : List Check := [
  .ping, .npm, .node, .registry, .git, .bin, .cachePermission, .localModules,
  .globalModules, .localBin, .globalBin, .verify]

def Check.title : Check → String
  | .ping => "Connecting to the registry"
  | .npm => "Checking npm version"
  | .node => "Checking node version"
  | .registry => "Checking configured npm registry"
  | .git => "Checking for git executable in PATH"
  | .bin => "Checking for global bin folder in PATH"
  | .cachePermission => "Checking permissions on cached files (this may take awhile)"
  | .localModules => "Checking permissions on local node_modules (this may take awhile)"
  | .globalModules => "Checking permissions on global node_modules (this may take awhile)"
  | .localBin => "Checking permissions on local bin folder"
  | .globalBin => "Checking permissions on global bin folder"
  | .verify => "Verifying cache contents (this may take awhile)"

def Check.groups : Check → List String
  | .ping => ["connection", "ping", "registry"]
  | .npm | .node => ["versions"]
  | .registry => ["registry"]
  | .git | .bin => ["environment"]
  | .cachePermission => ["permissions", "cache"]
  | .localModules | .globalModules | .localBin | .globalBin => ["permissions"]
  | .verify => ["cache"]

def Check.posix : Check → Bool
  | .cachePermission | .localModules | .globalModules | .localBin | .globalBin | .verify => true
  | _ => false

def actions (args : List String) (windows : Bool) : List Check :=
  checks.filter fun c => !(windows && c.posix) && (args.isEmpty || args.any (c.groups.contains ·))

abbrev Outcome := Except String String

/-- doctor.js#checkPing prefixes only codes of the form E followed by
    exactly three decimal digits. Transport errors may have no code. -/
def pingFailure (code message : String) : String :=
  match code.toList with
  | ['E',a,b,c] =>
    if a.isDigit && b.isDigit && c.isDigit then String.ofList [a,b,c] ++ " " ++ message
    else message
  | _ => message

/-- Keep unsupported proxy diagnostics to the protocol and host. Never
    include user information, paths, query strings or fragments. -/
def proxyFailure? (proxy : Registry.Proxy.Settings) (url code message : String) : Option String := do
  guard (code == "ERR_INVALID_URL" && message == "Invalid proxy URL")
  let dest ← Registry.Address.parse url
  let raw ← Registry.Proxy.select proxy dest
  let value ← Config.Url.option raw
  let scheme := (value.splitOn ":").headD ""
  guard (!["http","https","socks","socks4","socks4a","socks5","socks5h"].contains scheme)
  let host := ((Registry.Http.authority value).splitOn "@").getLast?.getD ""
  guard (!host.isEmpty && host.toList.all (fun c => c.isAlphanum || ".-:[]_".contains c))
  guard (!CLI.Trace.sensitive scheme && !CLI.Trace.sensitive host)
  return s!"Invalid protocol `{scheme}:` connecting to proxy `{host}`"

def pingError (proxy : Registry.Proxy.Settings) (url : String) (err : Registry.Http.Failure) : Outcome :=
  let message := (proxyFailure? proxy url err.code err.message).getD err.message
  .error (pingFailure err.code message)

def versionError (proxy : Registry.Proxy.Settings) (url kind : String)
    (err : Registry.Http.Failure) : Outcome :=
  match proxyFailure? proxy url err.code err.message with
  | some text => .error ("Error: " ++ text)
  | none => .error (kind ++ ": " ++ err.message)

def Check.activity? : Check → Option String
  | .ping => some "Pinging registry"
  | .npm => some "Getting npm package information"
  | .node => some "Getting Node.js release information"
  | .git => some "Finding git in your PATH"
  | .bin => some "getBinPath Finding npm global bin in your PATH"
  | .verify => some "verifyCachedFiles Verifying the npm cache"
  | _ => none

def info (cfg : Config.Layers) (text : String) : String :=
  CLI.Trace.terminal cfg (CLI.Trace.event .info "doctor" text)

def verification (cfg : Config.Layers) (stats : Json) : String :=
  info cfg ("verifyCachedFiles Verification complete. Stats: " ++ stats.render "  ")

structure Report where
  check : Check
  outcome : Outcome
  log : String := ""

def verified (cfg : Config.Layers) (count : Nat) (stats : Json) (warnings : String) : Report :=
  ⟨.verify, .ok s!"verified {count} tarballs", warnings ++ verification cfg stats⟩

def Report.render (r : Report) (color : Bool) : String :=
  let paint := fun code => CLI.paint color code "39"
  let text := match r.outcome with
    | .ok detail => paint "32" "Ok" ++ if detail.isEmpty then "" else "\n" ++ detail
    | .error reason => paint "31" "Not ok" ++ "\n" ++ paint "36" reason
  r.check.title ++ "\n" ++ text ++ "\n\n"

def summary (cfg : Config.Layers) (reports : List Report) : CLI.Result :=
  let silent := cfg.string "loglevel" == "silent"
  let err := if reports.all (·.outcome.isOk) then ({} : CLI.Result) else
    CLI.commandError cfg "" (if silent then
      "Some problems found. Check logs or disable silent mode for recommendations."
      else "Some problems found. See above for recommendations.")
  let output := if silent then "" else String.join (reports.map (·.render cfg.stdoutColor))
  let logs := info cfg "Running checkup" ++ String.join (reports.map fun r =>
    (r.check.activity?.map (info cfg)).getD "" ++ r.log)
  {err with stdout := output ++ err.stdout, stderr := logs ++ err.stderr}

def newer (a b : String) : Bool :=
  match SemVer.parse a, SemVer.parse b with
  | some x, some y => SemVer.cmp x y == .gt
  | _, _ => false

def highest (versions : List String) : String :=
  versions.foldl (fun best v => if newer v best then v else best) "0.0.0"

def recommend (current : String) (data : List Json) : String :=
  let series := SemVer.Range.parse ("^" ++ current)
  let lts := highest ((data.filter (fun r => Package.Update.truthy (r.get "lts"))).map (·.text "version"))
  let same := highest ((data.map (·.text "version")).filter fun v => series.any (·.satisfies v))
  if newer same lts then same else lts

def nodeVersion (current : String) (data : Json) : Outcome := do
  let .arr releases := data | throw "TypeError: data is not iterable"
  let selected := recommend current releases
  if newer selected current then throw s!"Use node {selected} (current: {current})"
  return s!"current: {current}, recommended: {selected}"

def npmVersion (current latest : String) : Outcome :=
  if newer latest current then .error s!"Use npm v{latest}"
  else .ok s!"current: v{current}, latest: v{latest}"

def registry (url : String) : Outcome :=
  let defaultUrl := "https://registry.npmjs.org/"
  if url == defaultUrl then .ok ("using default registry (" ++ defaultUrl ++ ")")
  else .error ("Try `npm config set registry=" ++ defaultUrl ++ "`")

def nodeKeys : List String := ["cache", "offline", "prefer-offline", "prefer-online", "cafile",
  "fetch-timeout", "fetch-retries", "fetch-retry-factor", "fetch-retry-mintimeout", "fetch-retry-maxtimeout"]

/-- The Node.js release index is independent of the registry, even when the
    caller has configured credentials under nodejs.org. -/
def nodeConfig (cfg : Config.Layers) : Config.Layers :=
  {atSource := fun source => {bindings := (cfg.atSource source).bindings.filter (nodeKeys.contains ·.1)}}

end Vnpm.Doctor
