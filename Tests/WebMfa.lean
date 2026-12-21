import Vnpm.Runtime.Mfa

namespace Tests.WebMfa

open Vnpm Registry Config

private def reply (target page poll : String) : Http.Response :=
  let body := Json.obj [("authUrl",.str page),("doneUrl",.str poll)]
  ⟨target,401,"Unauthorized",[("www-authenticate","OTP")],body.render.toUTF8,false,1⟩

def run : IO Unit := do
  let base := "https://registry.invalid/"
  let scope := base ++ "org/"
  let page := "https://accounts.invalid/approve"
  let target := scope ++ "pkg/write"
  let user : Layer := {bindings := [("registry",.text base),("@org:registry",.text scope)]}
  let cfg := Layers.set {} .user user
  let r := reply target page (scope ++ "status?id=1")
  let some d := WebMfa.dialog cfg r | throw (IO.userError "web OTP in selected scope")
  unless d.login == page && d.poll.format == scope ++ "status?id=1" &&
      !(WebAuth.pollRequest d).cache && (WebAuth.pollRequest d).headers.isEmpty do
    throw (IO.userError "web OTP request")
  for other in [base ++ "status",base ++ "org-other/status",scope ++ "../status",
      "https://registry.npmjs.org/org/status","https://registry.invalid:8080/org/status",
      scope ++ "s%2ft",scope ++ "status#fragment"] do
    if (WebMfa.dialog cfg (reply target page other)).isSome then throw (IO.userError "OTP path escaped")
  let project := Layers.set {} .project user
  let overridden := cfg.set .cli {bindings :=
    [("registry",.text page),("@org:registry",.text page)]}
  for c in [project,overridden] do
    if (WebMfa.dialog c r).isSome then throw (IO.userError "no active authority for OTP")
  for bad in [reply target "http://accounts.invalid/login" (scope ++ "status"),
      reply target "https://account:secret@example.invalid/login" (scope ++ "status"),
      {r with headers := [("www-authenticate","Bearer")]},{r with status := 403}] do
    if (WebMfa.dialog cfg bad).isSome then throw (IO.userError "invalid challenge")
  IO.println "Web OTP paths, credential boundaries and challenge authorization passed."

end Tests.WebMfa
