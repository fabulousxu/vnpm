import Vnpm.Config.Validation
import Vnpm.Config.Dependencies

namespace Tests.Validation

open Vnpm.Config

def run : IO Unit := do
  let ctx : Context := ⟨"/app", "/home/guest", "/npm", "/bin/node", []⟩
  let browser := fun src => (Validation.check ctx src "browser" (.text "viewer")).toOption
  unless browser .cli == some (.flag true) && browser .env == some (.text "viewer") &&
      (Validation.check ctx .cli "browser" (.flag false)).toOption == some (.flag false) do
    throw (IO.userError "browser coercion depends on the source")
  let cli : Layer := { bindings := [("save-dev", .flag false), ("location", .text "bad")] }
  let env : Layer := { bindings := [("save-peer", .flag true), ("tag", .text "test")] }
  unless (Validation.visibleEnv cli env).bindings == [("tag", .text "test")] do
    throw (IO.userError "unexpected environment precedence")
  let (valid, warnings) := Validation.clean ctx .cli cli
  unless valid.bindings == [("save-dev", .flag false)] && warnings.length == 2 do
    throw (IO.userError "expected invalid location diagnostic")
  let .error _ := Validation.exclusions [] ["save-dev", "save-peer"] |
    throw (IO.userError "mutually exclusive flags accepted")
  let .ok () := Validation.exclusions [] ["save", "save-peer"] |
    throw (IO.userError "independent flags rejected")
  -- workspaces/config/lib/definitions/definitions.js buildOmitList.
  let cfg := (({} : Layers).set .defaults (defaults ctx)).set .cli {
    bindings := [("production", .flag true), ("include", .text "dev"),
      ("omit", .text "peer"), ("omit", .text "peer"), ("optional", .flag false)] }
  let actual := Dependencies.flatten cfg
  unless actual.values "omit" == [.text "peer", .text "optional"] &&
      actual.values "include" == [.text "dev"] do throw (IO.userError "omit precedence")
  IO.println "Configuration type, exclusion and dependency selection tests passed."

end Tests.Validation
