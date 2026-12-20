import Vnpm.Registry.Logout

namespace Tests.Logout

open Vnpm Config Registry.Logout

private def check (test : Bool) (why : String) : IO Unit := unless test do throw (IO.userError why)

def run : IO Unit := do
  let user : Layer := {bindings := [("//host/:_authToken",.text "user"),("//host/s/:_authToken",.text "@sub/")]}
  let project : Layer := {bindings := [("//host/:_authToken",.text "project")]}
  let cfg := (({} : Layers).set .user user).set .project project
  let .ok p := plan cfg "https://host/" | throw (IO.userError "missing project plan")
  let .ok sub := plan cfg "https://host/s/" | throw (IO.userError "missing nested plan")
  check (p.location == .project && sub.location == .user) "authorization origin"
  check (path "@sub/" == "/-/user/token/%40sub%2F") "path component"
  for url in ["http://host/","https://host/s","https://host/other/","https://host/?q=1"] do
    let .error .ambiguous := plan cfg url | throw (IO.userError ("unsafe endpoint " ++ url))
  let doc := Ini.decode "//host/:_authToken=synthetic\n//host/s/:_authToken=child\n[settings]\nname=ok\n"
  let cleaned := clear doc p.erase
  check (Ini.encode cleaned == "//host/s/:_authToken=child\n\n[settings]\nname=ok\n") "retain other scopes"
  let calls ← IO.mkRef (#[] : Array String)
  let send := fun token => calls.modify (·.push (path token))
  let save := fun _ => calls.modify (·.push "save")
  perform true p.action send save
  check (← calls.get).isEmpty "preview side effect"
  try
    perform false p.action (fun _ => throw (IO.userError "remote")) save
    throw (IO.userError "missing remote failure")
  catch e =>
    check (e.toString == "remote" && (← calls.get).isEmpty) "save on revocation failure"
  perform false sub.action send save
  perform false .localOnly send save
  check ((← calls.get) == #["/-/user/token/%40sub%2F","save","save"]) "revocation order"
  IO.println "Logout source, scoped cleanup and revocation ordering passed."

end Tests.Logout
