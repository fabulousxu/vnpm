import Vnpm.Config.Auth

namespace Tests.Auth

open Vnpm Vnpm.Config Vnpm.Config.Auth

def run : IO Unit := do
  let some reg := scope? "https://user:dummy@EXAMPLE.test:443/one/two/../index?q=test#private" |
    throw (IO.userError "invalid registry")
  unless reg == "//example.test/one/" && (scope? "invalid").isNone do
    throw (IO.userError "wrong auth scope")
  -- test/lib/commands/config.js, "repairs all configs by default".
  let key := reg ++ ":_authToken"
  let cfg := (({} : Layers).set .user {
    raw := some "_authToken=dummy-token\nusername=dummy-user\n"
    bindings := [("_authToken", .text "dummy-token"), ("username", .text "dummy-user")] }).set
    .project { bindings := [(key, .text "dummy-existing")] }
  let issues := problems cfg reg
  unless issues == [⟨.user, "_authToken", some key⟩, ⟨.user, "username", none⟩] &&
      !(invalidMessage issues).contains "dummy" && !(summary issues).contains "dummy" do
    throw (IO.userError "invalid auth report")
  let [change] := repair cfg issues | throw (IO.userError "scope changed unrelated file")
  unless change.location == .user && change.doc.entries.isEmpty do
    throw (IO.userError "overrode existing scoped credential")
  let restricted := cfg.set .cli { bindings := [("location", .text "project")] }
  unless (selected restricted issues).isEmpty do throw (IO.userError "ignored --location")
  IO.println "Credential scope, diagnostics, repair and collision tests passed."

end Tests.Auth
