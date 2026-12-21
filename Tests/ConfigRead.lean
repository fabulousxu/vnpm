import Vnpm.Commands.Config

namespace Tests.ConfigRead

open Vnpm Vnpm.Config

def run : IO Unit := do
  -- test/lib/commands/config.js "config get private key", "config redacted values".
  let ctx : Context := ⟨"/app", "/home/test", "/app/npm", "/usr/bin/node", [], []⟩
  let initial := ({} : Layers).set .defaults (defaults ctx)
  let cfg := resolvePaths (initial.set .user {
    bindings := [("prefix", .text "/custom"), ("//registry/:_authToken", .text "dummy-credential"),
      ("proxy", .text "https://demo:dummy-credential@proxy.test/")] })
  unless defaultEntries.length == 191 && CLI.configKeys == defaultEntries.map Prod.fst &&
      cfg.string "globalconfig" == "/custom/etc/npmrc" && cfg.values "workspace" == [] &&
      cfg.render "cache-max" == "Infinity" && cfg.render "missing" == "undefined" do
    throw <| IO.userError "default configuration"
  for key in ["_unknown", "password", "username", "//registry/:_authToken", "proxy"] do
    let result ← ConfigCommand.get {ctx, config := cfg, paths := ⟨"/app","/custom"⟩} ["tag", key]
    unless result.exitCode == 1 && result.stdout.isEmpty && !result.stderr.contains "dummy-credential" do
      throw <| IO.userError "leaked value from mixed query"
  unless !cfg.publicJson.render.contains "dummy-credential" &&
      ConfigCommand.displayValue "_password" (.str "dummy-credential") == "_password = (protected)" &&
      redact "https://user:pass@example.test/" == "https://user:***@example.test/" &&
      redact "id 01234567-89ab-cdef-0123-456789abcdef" == "id ***" &&
      redact ("npm_" ++ String.ofList (List.replicate 36 'x')) == "npm_***" &&
      redact "npm_short" == "npm_short" do throw <| IO.userError "redaction"
  unless url? "HTTPS://EXAMPLE.ORG:443" == some "https://example.org/" &&
      url? "http://host:8080/p" == some "http://host:8080/p" &&
      (url? "invalid").isNone do throw <| IO.userError "registry URL"
  IO.println "Configuration defaults, retrieval and protected field tests passed."

end Tests.ConfigRead
