import Vnpm.Registry.ReleasePolicy
import Vnpm.Registry.Metadata
import Vnpm.Runtime.Fetch
import Vnpm.CLI.RegistryError
import Vnpm.Registry.SourcePolicy
import Vnpm.Data.JsonError

namespace Vnpm.Runtime.HttpClient

open Config CLI Registry.Http

def packumentRequest (cfg : Layers) (target : Package.Spec.Request) (full : Bool) : Request :=
  Registry.Metadata.request (registry cfg target.scope?) target full

def invalidJson (res : Response) : String :=
  "invalid json response body at " ++ redact res.url ++ " reason: " ++ JsonError.describe res.text false

def jsonBody (cfg : Layers) (res : Response) : Except Result Json := do
  if let some doc := res.json then return doc
  let code := "FETCH_ERROR"
  let summary := invalidJson res
  let stderr := ScriptLog.line cfg "error" "code" code ++ ScriptLog.line cfg "error" "errno" code ++
    logLines cfg "error" summary ++ exitLog cfg
  throw {exitCode := 1, stdout := if cfg.flag "json" then jsonError code summary else "", stderr}

structure Packument where
  data : Json
  notice : String
  deriving Repr

structure PackageError where
  code : String := ""
  exception : String := "Error"
  message : String := ""
  notice : String := ""
  status : Option Nat := none
  result : Result
  missing : Option (String × String) := none
  mismatch : Option (String × Integrity.Hash) := none
  deriving Repr

/-- Only the displayed response loses a duplicate notice. The transfer and
    the cache retain the original headers. -/
def Client.forDisplay (cl : Client) (r : Response) : IO Response := do
  let some text := r.headers.lookup "npm-notice" | return r
  if ["verbose", "silly"].contains (cl.cfg.string "loglevel") ||
      (RegistryError.notice cl.cfg r).isEmpty then return r
  if (← cl.notices.get).contains text then
    return {r with headers := r.headers.filter (·.1 != "npm-notice")}
  cl.notices.modify (·.insert text)
  return r

private def Client.decodePackument (cl : Client) (req : Request) (raw : Outcome) :
    IO (Except PackageError Packument) := do
  let mut result := raw
  if let .ok r := result then result := .ok (← cl.forDisplay r)
  return do
    let res ← (RegistryError.check cl.cfg req result).mapError fun e =>
      let missing := result.toOption.bind fun r =>
        if r.status == 404 then some (RegistryError.messageFor r, req.packageId) else none
      let notice := (result.toOption.map (RegistryError.notice cl.cfg)).getD ""
      let (code, exception, message) := match result with
        | .error err => (err.code, if err.code == "ENOTCACHED" then "Error" else "FetchError", err.message)
        | .ok r =>
          let cause := RegistryError.cause r
          (cause.code, cause.name, cause.message)
      {code, result := e, missing, notice, exception, message, status := result.toOption.map (·.status)}
    let notice := RegistryError.notice cl.cfg res
    let mut doc ← (jsonBody cl.cfg res).mapError fun e =>
      {code := "FETCH_ERROR", notice, exception := "FetchError", message := invalidJson res,
       result := {e with stderr := notice ++ e.stderr}}
    if let some length := (res.headers.lookup "content-length").bind String.toNat? then
      if doc == .null then
        let message := "Cannot set properties of null (setting '_contentLength')"
        throw {notice, message, result := commandError cl.cfg "" message}
      doc := doc.set "_contentLength" (.num ⟨length, 0⟩)
    return ⟨doc, notice⟩

/-- A compact metadata 404 requests a second read with full Accept headers.
    Return none only for this case so a caller can queue the second GET
    behind other pending first attempts without retaining response bodies. -/
def Client.firstPackument (cl : Client) (target : Package.Spec.Request) (full : Bool)
    (respectCutoff := true) (initialMiss := false) : IO (Option (Except PackageError Packument)) := do
  let full := full || (respectCutoff && (Registry.ReleasePolicy.cutoff cl.cfg 0).isSome)
  let req := packumentRequest cl.cfg target full
  let result ← cl.fetch req initialMiss
  if let .ok r := result then
    if !full && r.status == 404 then return none
  return some (← cl.decodePackument req result)

def Client.packument (cl : Client) (target : Package.Spec.Request) (full := true)
    (respectCutoff := true) (recheck : Option (IO (Option Json)) := none) (initialMiss := false) :
    IO (Except PackageError Packument) := do
  if let some packet ← cl.firstPackument target full respectCutoff initialMiss then return packet
  -- Pacote retains its original cache key. Consult that memory cache
  -- again before a second GET.
  if let some lookup := recheck then
    if let some doc ← lookup then return .ok ⟨doc,""⟩
  let req := packumentRequest cl.cfg target true
  cl.decodePackument req (← cl.fetch req)

end Vnpm.Runtime.HttpClient
