import Vnpm.Config.Validation
import Vnpm.Config.Before
import Vnpm.CLI.Argv
import Vnpm.Config.Dependencies

namespace Tests.Validation

open Vnpm.Config

def run : IO Unit := do
  let ctx : Context := ⟨"/app", "/home/guest", "/npm", "/bin/node", [], ["127.0.0.1","::1"]⟩
  -- workspaces/config/lib/definitions/definitions.js getLocalAddresses.
  for value in [Value.null, .text "127.0.0.1", .text "::1"] do
    unless (Validation.check ctx .cli "local-address" value).toOption == some value do
      throw (IO.userError "local address rejected")
  unless (Validation.check ctx .cli "local-address" (.text "192.0.2.1")).toOption.isNone do
    throw (IO.userError "unassigned address accepted")
  let isolated := {ctx with localAddresses := []}
  unless (Validation.check isolated .cli "local-address" .null).toOption == some .null &&
      (Validation.check isolated .cli "local-address" (.text "::1")).toOption.isNone do
    throw (IO.userError "No assigned addresses")
  let invalid : Layer := {bindings := [("local-address", .text "192.0.2.1")]}
  unless (Validation.cleanEvents isolated .cli invalid).2 == [
      [.text "invalid config", .text "local-address=\"192.0.2.1\"", .text "set in command line options"],
      [.text "invalid config", .text "Must be", .null]] do
    throw (IO.userError "Local address raw warning")
  for (settings,reason) in [(isolated, "null"), (ctx, "one of: null, 127.0.0.1, ::1"),
      ({ctx with localAddresses := ["::1"]}, "one of: null, ::1")] do
    let (out, messages) := Validation.clean settings .cli invalid
    unless out.bindings.isEmpty && messages == [
        "invalid config local-address=\"192.0.2.1\" set in command line options",
        "invalid config Must be " ++ reason] do
      throw (IO.userError "Local address choice diagnostic")
  let (layer, problems) := Validation.clean ctx .cli {
    bindings := [("omit", .text "unknown"), ("scopes", .null), ("replace-registry-host", .flag false)] }
  unless problems.length == 2 && layer.bindings.lookup "omit" == some .emptyList &&
      layer.bindings.lookup "replace-registry-host" == some (.text "false") &&
      (layer.asJson "scopes" .cli).render == "[null]" do
    throw (IO.userError "explicit list and mixed-type CLI options")
  let layered := (({} : Layers).set .user {bindings := [("omit", .text "dev")]}).set .cli layer
  unless (layered.values "omit").isEmpty && layered.render "scopes" == "" do
    throw (IO.userError "empty CLI array must shadow inherited list")
  for (s,n) in [("0X10",16),("0b101",5),("0O15",13),("+42",42),("12.",12)] do
    unless (Numeric.parse? s).map Value.render == some (toString n) do
      throw (IO.userError ("numeric option rejected: " ++ s))
  unless ["0x","0o9","0b2","-0x1",".."].all (Numeric.parse? · |>.isNone) do
    throw (IO.userError "invalid radix or decimal")
  unless Before.parse "1970-01-01" == some (.utc 0) &&
      Before.parse "1970-01-01T01:30:00+0130" == some (.utc 0) &&
      Before.parse "1970-01-01T00:00:00" == some (.wall 0) &&
      Before.parse "1/1/1970" == some (.wall 0) && (Before.parse "1970-13-01").isNone do
    throw (IO.userError "calendar or clock source")
  let .ok args := Vnpm.CLI.Argv.parse ["--tag","--","--global","exact"] |
    throw (IO.userError "string delimiter")
  unless args.positional == ["--global","exact"] && args.options == [("tag",.flag true)] do
    throw (IO.userError "end of options consumed by a string")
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
