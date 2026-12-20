import Vnpm.Registry.Redirect
import Vnpm.Registry.Http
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

structure Client where
  cfg : Layers
  command : String
  platform : Lifecycle.Platform
  headers : Headers
  notices : IO.Ref (Std.HashSet String)

def client (loaded : Loaded) (command : String) : IO (Except Failure Client) := do
  let cfg := loaded.config
  let facts ← match ← nodeInfo loaded.ctx with
    | .error msg => return .error ⟨"", msg⟩
    | .ok info => pure info
  let platform : Lifecycle.Platform := ⟨facts.versions.text "node", facts.platform, facts.arch⟩
  let headers := [("user-agent", Lifecycle.userAgent cfg platform),
    ("npm-auth-type", if (cfg.string "otp").isEmpty then cfg.string "auth-type" else "legacy"), ("npm-scope", cfg.string "scope"),
    ("npm-command", command), ("accept", "*/*"), ("accept-encoding", "gzip,deflate"),
    ("connection", "keep-alive")]
  return .ok ⟨cfg, command, platform, headers.filter (!·.2.isEmpty), ← IO.mkRef {}⟩

def Client.prepare (cl : Client) (req : Request) : Request :=
  let defaults := cl.headers.filter fun (k, _) => (req.headers.lookup k).isNone
  Registry.Credentials.attach cl.cfg {req with headers := req.headers ++ defaults}

private def transportFailure (url : String) (exitCode : UInt32) : Failure :=
  let (code, reason) := match exitCode.toNat with
    | 6 => ("ENOTFOUND", "could not resolve host")
    | 7 => ("ECONNREFUSED", "connection refused")
    | 28 => ("ETIMEDOUT", "request timed out")
    | 35 | 60 => ("EPROTO", "TLS connection failed")
    | 56 => ("ECONNRESET", "connection reset")
    | _ => ("EFETCH", "transport failed")
  ⟨code, "request to " ++ redact url ++ " failed, reason: " ++ reason⟩

/-- Raw binary GET. Never pass registry data through a shell, curlrc, the
    command line, the inherited environment or automatic redirect handling. -/
private def curl (cfg : Layers) (req : Request) : IO Outcome := do
  let some input := curlInput req | return .error ⟨"ERR_INVALID_URL", "Invalid URL or request header"⟩
  let timeout := Cache.seconds (number cfg "fetch-timeout" 300000)
  let mut args := #["--disable", "--silent", "--globoff", "--http1.1", "--proto", "=http,https",
    "--include", "--compressed", "--suppress-connect-headers", "--max-time", timeout, "--config", "-"]
  let mut input := input
  let proxy := cfg.string "https-proxy" (cfg.string "proxy")
  if !proxy.isEmpty then
    unless safeUrl proxy do return .error ⟨"ERR_INVALID_URL", "Invalid proxy URL"⟩
    input := input ++ "proxy = " ++ quoteOption proxy ++ "\n"
    args := args ++ #["--noproxy", cfg.string "noproxy"]
  let output ← IO.Process.binOutput {cmd := "/usr/bin/curl", args, inheritEnv := false} (some input.toUTF8)
  if output.exitCode != 0 then return .error (transportFailure req.url output.exitCode)
  let some response := parseResponse req.url output.stdout |
    return .error ⟨"EINVALIDRESPONSE", "Invalid response from registry"⟩
  return .ok response

private def retry (result : Outcome) : Bool :=
  match result with
  | .error err => ["ECONNRESET", "ECONNREFUSED", "ETIMEDOUT"].contains err.code
  | .ok response => retryStatus response.status

private def attempt (cl : Client) (req : Request) : IO Outcome := do
  let cfg := cl.cfg
  let count := number cfg "fetch-retries" 2
  let bound := min (number cfg "fetch-retry-maxtimeout" 60000) 2147483647
  let factor := number cfg "fetch-retry-factor" 10
  let mut delay := min bound (number cfg "fetch-retry-mintimeout" 10000)
  let mut result ← curl cfg req
  for _ in [:count] do
    if !retry result then break
    IO.sleep delay.toUInt32
    result ← curl cfg req
    delay := min bound (delay * factor)
  return result

/-- Redirects are explicit and bounded. Never re-attach the command's
    original credentials after following a Location header. -/
private def send (cl : Client) (req : Request) : IO Outcome := do
  let mut current := req
  for hop in [:21] do
    match ← attempt cl current with
    | .error e => return .error e
    | .ok r =>
      if !Registry.Redirect.follows r.status then return .ok r
      match Registry.Redirect.follow cl.cfg current r hop with
      | .error err => return .error err
      | .ok next => current := next
  return .error ⟨"EMAXREDIRECT", "maximum redirect reached at: " ++ redact current.url⟩

def Client.get (cl : Client) (req : Request) (stored : Option Response := none)
    (fresh := false) : IO Outcome :=
  dispatch (mode cl.cfg) req.url stored fresh (fun _ => send cl (cl.prepare req))

end Vnpm.Runtime.HttpClient
