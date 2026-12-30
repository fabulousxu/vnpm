import Vnpm.Config.CI
import Vnpm.Package.GitRemote
import Vnpm.Registry.Proxy
import Vnpm.Registry.Submit
import Vnpm.Runtime.Payload
import Vnpm.Registry.FetchLog
import Vnpm.Runtime.Node
import Vnpm.Runtime.Config
import Vnpm.Lifecycle.Environment
import Vnpm.Cache.Verify

namespace Vnpm.Runtime.HttpClient

open Config Registry.Http

def mode (cfg : Layers) : Mode :=
  {offline := cfg.flag "offline", preferOffline := cfg.flag "prefer-offline",
   preferOnline := cfg.flag "prefer-online"}

def registry (cfg : Layers) (scope : Option String := none) : String := Id.run do
  for raw in [scope.getD "", cfg.string "scope"] do
    if raw.isEmpty then continue
    let key := "@" ++ (raw.dropPrefix "@").toString ++ ":registry"
    let scopedUrl := cfg.string key
    if !scopedUrl.isEmpty then return scopedUrl
  return cfg.string "registry"

def number (cfg : Layers) (key : String) (fallback : Nat) :=
  (cfg.string key).toNat?.getD fallback

inductive Profile where
  | npm
  /-- Direct Arborist has its own HTTP user agent and takes the entire cache path. -/
  | arborist (cache : String)
  deriving Repr

structure Client where
  cfg : Layers
  command : String
  platform : Lifecycle.Platform
  headers : Headers
  notices : IO.Ref (Std.HashSet String)
  proxy : Registry.Proxy.Settings
  gitRefs : IO.Ref Package.GitRemote.Cache
  nodeExe : String
  profile : Profile := .npm
  report : Option (Registry.FetchLog.Event → IO Unit) := none
  /-- A library caller may supply a read-only transport. The cache and
      offline policy still run here. The flag requires anonymous access. -/
  relay : Option (Request → Bool → IO Outcome) := none
  /-- An HTTP relay alone never grants permission to fetch a Git repository. -/
  gitInspection : Package.Spec.Git → Option Package.GitRemote.Inspection := fun _ => none
  parallelism : Nat := 1
  heapLimit : Nat := 0
  /-- A scoped override belongs only to this derived client. Keep its exact
      binding for removal on reuse, never the CI identity response. -/
  temporary : Option (String × Value) := none

def Client.started (cl : Client) : IO Nat :=
  if cl.report.isSome then IO.monoMsNow else pure 0

def Client.completed (cl : Client) (verb : String) (r : Response) (started : Nat)
    (state : Registry.FetchLog.CacheState := .none) : IO Unit := do
  if let some send := cl.report then
    for event in Registry.FetchLog.complete verb r ((← IO.monoMsNow) - started) state do send event

def client (loaded : Loaded) (command : String) : IO (Except Failure Client) := do
  let cfg := loaded.config
  let facts ← match ← nodeInfo loaded.ctx (measureCache := true) with
    | .error msg => return .error ⟨"", msg⟩
    | .ok info => pure info
  let platform : Lifecycle.Platform := ⟨facts.versions.text "node", facts.platform, facts.arch⟩
  let headers := [("user-agent", Lifecycle.userAgent cfg platform (CI.agent loaded.ctx.env)),
    ("npm-auth-type", if (cfg.string "otp").isEmpty then cfg.string "auth-type" else "legacy"), ("npm-scope", cfg.string "scope"),
    ("npm-command", command), ("accept", "*/*"), ("accept-encoding", "gzip,deflate"),
    ("connection", "keep-alive")]
  return .ok {
    cfg, command, platform, headers := headers.filter (!·.2.isEmpty), notices := ← IO.mkRef {}
    proxy := Registry.Proxy.settings cfg loaded.ctx.env, gitRefs := ← IO.mkRef [], nodeExe := loaded.ctx.nodeExe
    parallelism := facts.parallelism, heapLimit := facts.heapLimit}

def Client.prepare (cl : Client) (req : Request) : Request :=
  let headers := if let .arborist _ := cl.profile then
      let p := cl.platform
      let agent := match req.headers.lookup "pacote-version" with
        | some version => "pacote/" ++ version ++ " node/v" ++ p.node
        | none => s!"npm-registry-fetch@20.0.1/node@v{p.node}+{p.arch} ({p.os})"
      [("user-agent", cl.cfg.string "user-agent" agent), ("accept", "*/*"),
        ("accept-encoding", "gzip,deflate"), ("connection", "keep-alive")]
    else cl.headers
  let defaults := headers.filter fun (k, _) => (req.headers.lookup k).isNone
  Registry.Credentials.attach cl.cfg {req with headers := req.headers ++ defaults}

def requestFailure (url code reason : String) : Failure :=
  ⟨code, "request to " ++ redact url ++ " failed, reason: " ++ reason⟩

private def transportFailure (url : String) (exitCode : UInt32) (diagnostic : String) : Failure :=
  let (code, reason) := match exitCode.toNat with
    | 6 =>
      let reason := match Registry.Address.parse url with
        | some address => "getaddrinfo ENOTFOUND " ++ redact (Registry.Proxy.hostname address)
        | none => "could not resolve host"
      ("ENOTFOUND", reason)
    | 7 => ("ECONNREFUSED", "connection refused")
    | 28 => ("ETIMEDOUT", "request timed out")
    | 60 =>
      if diagnostic.contains "certificate problem: self-signed certificate" then
        ("DEPTH_ZERO_SELF_SIGNED_CERT",
          "self-signed certificate; if the root CA is installed locally, try running Node.js with --use-system-ca")
      else ("EPROTO", "TLS connection failed")
    | 35 => ("EPROTO", "TLS connection failed")
    | 56 => ("ECONNRESET", "connection reset")
    | _ => ("EFETCH", "transport failed")
  requestFailure url code reason

namespace PackageRead

@[extern "vnpm_http_get"]
private opaque direct (url : @& String) (headers : @& Array String) (timeout : UInt32) :
    IO (Option (UInt32 × ByteArray))

/-- The optional in-process reader has no proxy, TLS, upload, authentication
    or interface-selection capabilities. Validate the wire fields before
    handing them to either libcurl or the isolated executable. -/
def eligible (req : Request) (proxy : Option String) (identity : Option (String × String))
    (change : Option Registry.Submit.Change) (localAddress : String) (timeout : Nat) : Bool :=
  change.isNone && identity.isNone && proxy.isNone && localAddress.isEmpty &&
    timeout ≤ 2147483647 && req.url.startsWith "http://" && !req.url.contains '?' &&
    (req.headers.lookup "pacote-req-type").any (["tarball", "packument"].contains ·) &&
    !req.headers.any (Registry.ResponseCache.sensitive ·.1) && safeUrl req.url && req.headers.all safeHeader

def lines (req : Request) : Array String :=
  (req.headers.map fun (key,value) => key ++ ": " ++ value).toArray

def decode (url : String) (code : UInt32) (bytes : ByteArray) (diagnostic : String) : Outcome :=
  if code != 0 then .error (transportFailure url code diagnostic)
  else match parseResponse url bytes with
    | none => .error ⟨"EINVALIDRESPONSE", "Invalid response from registry"⟩
    | some response => .ok response

def read? (req : Request) (proxy : Option String) (identity : Option (String × String))
    (change : Option Registry.Submit.Change) (localAddress : String) (timeout : Nat) :
    IO (Option Outcome) := do
  unless eligible req proxy identity change localAddress timeout do return none
  let some (code, raw) ← direct req.url (lines req) timeout.toUInt32 | return none
  return some (decode req.url code raw "")

end PackageRead

/-- Raw binary transport. Never pass registry data through a shell, curlrc, the
    command line, the inherited environment or automatic redirect handling. -/
private def curl (cl : Client) (req : Request) (initial : Option (String × String))
    (change : Option Registry.Submit.Change) (body : Option String) : IO Outcome := do
  let cfg := cl.cfg
  let some dest := Registry.Address.parse req.url | return .error ⟨"ERR_INVALID_URL", "Invalid URL"⟩
  let selected := Registry.Proxy.select cl.proxy dest
  let localAddress := cfg.string "local-address"
  let ms := number cfg "fetch-timeout" 300000
  if let some outcome ← PackageRead.read? req selected initial change localAddress ms then return outcome
  let some input := curlInput req | return .error ⟨"ERR_INVALID_URL", "Invalid URL or request header"⟩
  let timeout := Cache.seconds ms
  let args := #["--disable", "--silent", "--show-error", "--globoff", "--http1.1", "--proto", "=http,https",
    "--include", "--compressed", "--suppress-connect-headers", "--max-time", timeout, "--config", "-"]
  let mut input := input
  if !localAddress.isEmpty then
    if !safeValue localAddress || !localAddress.toList.all (fun c =>
        c.isDigit || "abcdefABCDEF.:".contains c) then
      return .error ⟨"EINVAL", "Invalid local address"⟩
    input := input ++ "interface = " ++ quoteOption localAddress ++ "\n"
  if let some action := change then
    input := input ++ "request = " ++ action.method.text ++ "\nheader = \"Expect:\"\n"
    if let some path := body then input := input ++ "data-binary = \"@" ++ path ++ "\"\n"
  if let some raw := selected then
    let some proxy := Registry.Proxy.address raw | return .error ⟨"ERR_INVALID_URL", "Invalid proxy URL"⟩
    input := input ++ "proxy = " ++ quoteOption proxy ++ "\n"
    if dest.scheme == "https" then input := input ++ "proxy-header = \"User-Agent:\"\n"
  if dest.scheme == "https" then
    let ca := cfg.string "cafile"
    if !ca.isEmpty && safeValue ca && (← isFile ca) then
      input := input ++ "cacert = " ++ quoteOption ca ++ "\n"
    if let some (cert, key) := initial then
      if Registry.Credentials.identity cfg dest == some (cert, key) && safeValue cert && safeValue key &&
          (← isFile cert) && (← isFile key) then
        input := input ++ "cert = " ++ quoteOption cert ++ "\nkey = " ++ quoteOption key ++ "\n"
  let output ← IO.Process.binOutput {cmd := "/usr/bin/curl", args, inheritEnv := false} (some input.toUTF8)
  return PackageRead.decode req.url output.exitCode output.stdout ((String.fromUTF8? output.stderr).getD "")

private def retry (result : Outcome) : Bool :=
  match result with
  | .error err => ["ECONNRESET", "ECONNREFUSED", "ETIMEDOUT"].contains err.code
  | .ok response => retryStatus response.status

private def directAttempt (cl : Client) (req : Request) (cert : Option (String × String))
    (change : Option Registry.Submit.Change := none) : IO Outcome :=
    Payload.withBody (change.bind (·.data)) fun path => do
  let cfg := cl.cfg
  let count := Registry.Submit.attempts (number cfg "fetch-retries" 2) change
  let bound := min (number cfg "fetch-retry-maxtimeout" 60000) 2147483647
  let factor := number cfg "fetch-retry-factor" 10
  let mut delay := min bound (number cfg "fetch-retry-mintimeout" 10000)
  let mut result ← curl cl req cert change path
  let mut attempts := 1
  for _ in [:count+1] do
    if !retry result then break
    if let some send := cl.report then
      let verb := (change.map (·.method.text)).getD "GET"
      if verb != "POST" then
        let reason := match result with
          | .ok r => toString r.status
          | .error e => e.code
        send (Registry.FetchLog.attempt verb req.url attempts reason)
    if attempts > count then break
    IO.sleep delay.toUInt32
    result ← curl cl req cert change path
    attempts := attempts + 1
    delay := min bound (delay * factor)
  return result.map fun r => {r with attempts}

/-- There is no fallback from a caller's transport to a direct connection.
    In particular a library GET capability does not authorize a mutation. -/
def attempt (cl : Client) (req : Request) (cert : Option (String × String))
    (change : Option Registry.Submit.Change := none) : IO Outcome :=
  if cl.relay.isSome then pure (.error ⟨"ENOTSUP","Direct transport is disabled"⟩)
  else directAttempt cl req cert change

/-- Redirects are explicit and bounded. Never re-attach the command's
    original credentials after following a Location header. -/
private def send (cl : Client) (req : Request) : IO Outcome := do
  let mut current := req
  let mut cert := (Registry.Address.parse req.url).bind (Registry.Credentials.identity cl.cfg)
  for hop in [:21] do
    match ← attempt cl current cert with
    | .error e => return .error e
    | .ok r =>
      if !Registry.Redirect.follows r.status then return .ok r
      match Registry.Redirect.follow cl.cfg current r hop with
      | .error err => return .error err
      | .ok next =>
        if !(Registry.Address.parse current.url).any (fun src =>
            (Registry.Address.parse next.url).any (Registry.Address.sameOrigin src)) then cert := none
        current := next
  return .error ⟨"EMAXREDIRECT", "maximum redirect reached at: " ++ redact current.url⟩

def Client.get (cl : Client) (req : Request) (stored : Option Response := none)
    (fresh := false) : IO Outcome :=
  dispatch (mode cl.cfg) req.url stored fresh fun _ =>
    match cl.relay with
    | some read => read req false
    | none => send cl (cl.prepare req)

/-- A public archive never receives registry credentials, client keys,
    proxy configuration or automatic redirects. -/
def publicRequest (defaults : Headers) (req : Request) : Request :=
  let headers := req.headers ++ defaults.filter fun (k, _) => (req.headers.lookup k).isNone
  {req with headers := headers.filter fun (key, _) => !Registry.ResponseCache.sensitive key}

def Client.publicGet (cl : Client) (req : Request) (stored : Option Response := none)
    (fresh := false) : IO Outcome :=
  dispatch (mode cl.cfg) req.url stored fresh fun _ =>
    match cl.relay with
    | some read => read req true
    | none => attempt {cl with proxy := {}} (publicRequest cl.headers req) none

end Vnpm.Runtime.HttpClient
