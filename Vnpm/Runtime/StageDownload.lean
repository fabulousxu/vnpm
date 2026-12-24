import Vnpm.Archive.StageDownload
import Vnpm.Runtime.PackOutput
import Vnpm.Runtime.Contents
import Vnpm.Runtime.RegistryAPI
import Vnpm.CLI.TarLog

namespace Vnpm.Runtime.Staged

open CLI Config RegistryAPI Vnpm.Archive.StageDownload

/-- Run only after the bounded decoder reports a malformed gzip stream,
    never after a size failure. No path or registry header reaches gzip. -/
def gzipError (cfg : Layers) (data : ByteArray) : IO Result := do
  let detail ← IO.Process.binOutput {cmd := "/usr/bin/gzip",args := #["-t"],inheritEnv := false} (some data)
  let reason := gzipReason data (Utf8.decode detail.stderr)
  let (code,errno) := if reason == "unexpected end of file" then ("Z_BUF_ERROR",5) else ("Z_DATA_ERROR",3)
  let message := "zlib: " ++ reason
  let line := ScriptLog.line cfg "error"
  let text := line "code" code ++ ScriptLog.line cfg "error" "errno" ("-" ++ toString errno) true ++
    line "" message ++ line "cause" reason ++ exitLog cfg
  return {exitCode := (256 - errno).toUInt32,stderr := text,
          stdout := if cfg.flag "json" then jsonError code message reason else ""}

def storeError (listing : Json) (e : Result) : Result := Id.run do
  let stdout := redact e.stdout
  let stderr := redact e.stderr
  let .ok message := Json.parse stdout | return {e with stdout,stderr}
  let all := Json.object (listing.fields ++ message.fields)
  return {e with stdout := all.render "  " ++ "\n",stderr}

def download (loaded : Loaded) (cl : HttpClient.Client) (ep : Endpoint) (id : String) : Run Unit := do
  let cfg := cl.cfg
  log (ScriptLog.line cfg "notice" "" ("Downloading staged package " ++ id))
  let data := (← fetch cl ep).body
  let raw ← match ← Archive.gunzip data with
    | .ok bytes => pure bytes
    | .error "invalid gzip stream" => throw (← gzipError cfg data)
    | .error other => throw (commandError cfg "TAR_BAD_ARCHIVE" other)
  let listing ← value cfg (inspect raw)
  let sha1 := Binary.hex (← digest .sha1 data)
  let sri := (← measure .sha512 data).render
  let r ← value cfg (← orderReport loaded.ctx.nodeExe listing.headers (report listing data sha1 sri))
  log (TarLog.render cfg (TarLog.events cfg r))
  let dest ← take ((destination r id).mapError (commandError cfg "EPACKUNSAFE"))
  let output := exportReport listing r
  take ((← PackOutput.write cfg loaded.ctx.cwd dest data).mapError (storeError output))
  emit (if cfg.flag "json" then output.render "  " else dest.text)

end Vnpm.Runtime.Staged
