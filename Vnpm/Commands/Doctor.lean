import Vnpm.Runtime.Doctor

namespace Vnpm.DoctorCommand

open Doctor CLI Vnpm.Runtime HttpClient

def ping (cl : Client) : IO Report := do
  let cli := cl.cfg.atSource .cli
  let cfg := cl.cfg.set .cli {cli with bindings := ("fetch-retries", .number ⟨0,0⟩) :: cli.bindings}
  let req := Ping.request cfg
  let started ← cl.started
  match ← (Client.get {cl with cfg} req) with
  | .error err => return ⟨.ping, pingError cl.proxy req.url err, ""⟩
  | .ok res =>
    cl.completed "GET" res started
    let r := if res.status < 400 then .ok "" else
      let cause := RegistryError.cause res
      .error (pingFailure cause.code cause.message)
    return ⟨.ping, r, RegistryError.notice cfg res⟩

def npm (cl : Client) : IO Report := do
  let target : Package.Spec.Request := ⟨"npm@latest", some "npm", "latest"⟩
  match ← cl.manifest target with
  | .error err =>
    let url := (packumentRequest cl.cfg target false).url
    return ⟨.npm, versionError cl.proxy url err.exception ⟨err.code, err.message⟩, err.notice⟩
  | .ok info => return ⟨.npm, Doctor.npmVersion cl.cfg.toolVersion (info.data.text "version"), info.notice⟩

def node (cl : Client) : IO Report := do
  let headers := [("user-agent", "make-fetch-happen/16.0.1 (+https://npm.im/make-fetch-happen)"),
    ("accept", "*/*"), ("accept-encoding", "gzip,deflate"), ("connection", "keep-alive")]
  let publicClient := {cl with cfg := nodeConfig cl.cfg, headers}
  let url := "https://nodejs.org/dist/index.json"
  match ← publicClient.fetch {url} with
  | .error err =>
    let kind := if err.code == "ENOTCACHED" then "Error" else "FetchError"
    return ⟨.node, versionError cl.proxy url kind err, ""⟩
  | .ok res =>
    let some doc := res.json | return ⟨.node, .error ("FetchError: " ++ invalidJson res), ""⟩
    return ⟨.node, nodeVersion ("v" ++ cl.platform.node) doc, ""⟩

def perform (loaded : Loaded) (cl : Client) (c : Check) : IO Report := do
  match c with
  | .ping => ping cl
  | .npm => npm cl
  | .node => node cl
  | .registry => return ⟨c, Doctor.registry (cl.cfg.string "registry"), ""⟩
  | .git => DoctorOps.git loaded
  | .bin => return DoctorOps.bin loaded
  | .verify => DoctorOps.verify cl
  | _ =>
    let some req := requirements cl.cfg loaded.paths c |
      throw (IO.userError "unknown permission check")
    DoctorOps.permissions loaded c req

/-- Only the registry client logs HTTP transfers. The release index uses
    make-fetch-happen directly. Preserve notice handling in the report. -/
def observe (loaded : Loaded) (cl : Client) (c : Check) : IO Report := do
  unless (c == .ping || c == .npm) && Trace.visible (displayLevel cl.cfg) false .http do
    return ← perform loaded cl c
  let lines ← IO.mkRef ""
  let send := fun ev => do
    let .http line := (ev : Registry.FetchLog.Event) | return ()
    let key := (line.takeWhile (· != ' ')).toString
    let text := if Registry.Http.safeValue line && !Trace.sensitive line
      then (line.drop (key.length + 1)).toString else "***"
    lines.modify (· ++ Trace.terminal cl.cfg (Trace.event .http key text))
  let report ← perform loaded {cl with report := some send} c
  return {report with log := (← lines.get) ++ report.log}

def run (loaded : Loaded) (args : List String) : IO Result := do
  let cl ← match ← client loaded "doctor" with
    | .error e => return commandError loaded.config e.code e.message
    | .ok value => pure value
  let mut reports := #[]
  for c in actions args (cl.platform.os == "win32") do
    let report ← try observe loaded cl c catch err => pure ⟨c, .error err.toString, ""⟩
    reports := reports.push report
  return summary cl.cfg reports.toList

end Vnpm.DoctorCommand
