import Vnpm.Config.Input

open Vnpm.Config

namespace Tests.Config

private def check [BEq α] [Repr α] (label : String) (got expected : α) : IO Unit := do
  unless got == expected do
    throw <| IO.userError s!"{label}: expected {repr expected}, got {repr got}"

def run : IO Unit := do
  -- config/lib/umask.js requires digits after the base marker.
  for value in ["0", "0o", "08", "0o9", "00a", "08.2", "-1", "0O7", ""] do
    check ("invalid mask " ++ value) (Umask.parse value) none
  for (s,n) in [("00",0),("01",1),("0o755",493),("0777",511),("01000",512),("777",777)] do
    check ("valid mask " ++ s) (Umask.parse s) (some n)
  for n in [0:1025] do
    check ("mask range " ++ toString n) (Umask.inRange n) (n < 512 : Bool)
  -- Exhaust every presence pattern independently of the loader's discovery order.
  let sources := [Source.defaults, .builtin, .global, .user, .project, .env, .cli]
  for mask in [0:128] do
    let mut layers : Layers := {}
    let mut expected := none
    for (s, n) in sources.zipIdx do
      if mask.testBit n then
        let v := Value.text s.label
        layers := layers.set s { bindings := [("x", v)] }
        expected := some (s, v)
    check s!"priority mask {mask}" (layers.find "x") expected
    check "missing" (layers.get "y") none
  let config := ({} : Layers).set .user { bindings := [("enabled", .flag true), ("key", .text "x")] }
  let override := config.set .env { bindings := [("enabled", .flag false), ("key", .null)] }
  check "negative override" (override.flag "enabled") false
  check "explicit null" (override.find "key") (some (.env, .null))

  -- workspaces/config/test/env-replace.js
  let env := [("foo", "bar"), ("bar", "baz"), ("more", "${foo}"), ("slash", "\\")]
  for (s, want) in [("${foo}", "bar"), ("${foo?}", "bar"), ("${foo}${bar}", "barbaz"),
      ("${foo?}${baz?}", "bar"), ("\\${foo}", "${foo}"), ("\\\\${foo}", "\\bar"),
      ("\\\\\\${foo}", "\\${foo}"), ("${baz}", "${baz}"), ("\\${baz}", "${baz}"),
      ("\\\\${baz}", "\\${baz}"), ("\\${foo?}", "${foo?}"), ("\\\\${foo?}", "\\bar"),
      ("${baz?}", ""), ("\\${baz?}", "${baz?}"), ("\\\\${baz?}", "\\"),
      ("${more}", "${foo}"), ("${slash}${foo}", "\\bar"), ("${", "${")] do
    check "env replacement" (interpolate env s) want
  check "env key normalization" (envKey? "Npm_CONFIG__AUTH_TOKEN") (some "_auth-token")
  check "scoped key" (envKey? "npm_config_//r/:_authToken") (some "//r/:_authToken")
  check "project walk" (Path.ancestors "/a/b/../c") ["/a/c", "/a", "/"]
  check "above root" (Path.absolute "/" "../../foo/") "/foo"
  let ctx : Context := ⟨"/work", "/users/u", "/app", "/bin/node", env, []⟩
  -- workspaces/config/test/parse-field.js and test/index.js
  let ini := parseFile ctx ("global\nprefix = ~/${foo}/./lib\n; ignore this\n" ++
    "workspace[]=a\nworkspace[]=b\nmessage='x=y'\nkey=a\\#b ; c\n[section]\nglobal=false")
  check "npmrc" ini [("key", .text "a#b"), ("message", .text "x=y"), ("workspace", .text "b"),
    ("workspace", .text "a"), ("prefix", .text "/users/u/bar/lib"), ("global", .flag true)]
  check "last wins" (parseFile ctx "global=false\r\nglobal=true") [("global", .flag true)]
  check "project fallback" (localBase "/cwd" none [⟨"/cwd", false, false⟩]) "/cwd"
  IO.println "Configuration lookup, interpolation and path tests passed."

end Tests.Config
