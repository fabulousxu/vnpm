import Vnpm.Runtime.Doctor

namespace Vnpm.DoctorCommand

open Doctor CLI Vnpm.Runtime HttpClient

def ping (cl : Client) : IO Report := do
  let cli := cl.cfg.atSource .cli
  let cfg := cl.cfg.set .cli {cli with bindings := ("fetch-retries", .number ⟨0,0⟩) :: cli.bindings}
  match ← (Client.get {cl with cfg} (Ping.request cfg)) with
  | .error err => return ⟨.ping, .error err.message, ""⟩
  | .ok res =>
    let r := if res.status < 400 then .ok "" else
      let cause := RegistryError.cause res
      let number := if cause.code == "E" ++ toString res.status then toString res.status ++ " " else ""
      .error (number ++ cause.message)
    return ⟨.ping, r, RegistryError.notice cfg res⟩

def npm (cl : Client) : IO Report := do
  match ← cl.manifest ⟨"npm@latest", some "npm", "latest"⟩ with
  | .error err => return ⟨.npm, .error (err.exception ++ ": " ++ err.message), err.notice⟩
  | .ok info => return ⟨.npm, Doctor.npmVersion cl.cfg.toolVersion (info.data.text "version"), info.notice⟩

def node (cl : Client) : IO Report := do
  let headers := [("user-agent", "make-fetch-happen/16.0.1 (+https://npm.im/make-fetch-happen)"),
    ("accept", "*/*"), ("accept-encoding", "gzip,deflate"), ("connection", "keep-alive")]
  let publicClient := {cl with cfg := nodeConfig cl.cfg, headers}
  match ← publicClient.fetch {url := "https://nodejs.org/dist/index.json"} with
  | .error err =>
    let kind := if err.code == "ENOTCACHED" then "Error" else "FetchError"
    return ⟨.node, .error (kind ++ ": " ++ err.message), ""⟩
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

def run (loaded : Loaded) (args : List String) : IO Result := do
  let cl ← match ← client loaded "doctor" with
    | .error e => return commandError loaded.config e.code e.message
    | .ok value => pure value
  let mut reports := #[]
  for c in actions args (cl.platform.os == "win32") do
    let report ← try perform loaded cl c catch err => pure ⟨c, .error err.toString, ""⟩
    reports := reports.push report
  return summary cl.cfg reports.toList

end Vnpm.DoctorCommand
