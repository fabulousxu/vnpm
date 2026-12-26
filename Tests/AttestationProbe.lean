import Vnpm.Registry.ReleaseCheck
import Vnpm.Runtime.Attestation

/- Offline option and serialization boundary for test/lib/commands/publish.js.
   No transport, signing, verification or submission runs in this probe. -/
open Vnpm Vnpm.Config Vnpm.Registry Vnpm.Runtime

private def attachments (loaded : Loaded) (pkg : Json) (file : String) : IO Json := do
  unless file == Path.absolute loaded.ctx.cwd "valid-bundle.json" do
    throw (IO.userError "unexpected provenance fixture")
  let (.ok bundle, _) ← (Attestation.readBundle loaded file).run.run {} |
    throw (IO.userError "unable to read fixture bundle")
  let opts : Publish.Options := {registry := "https://example.invalid/", nodeVersion := "24.0.0"}
  let .ok release := Publish.prepare ⟨loaded.ctx.cwd, loaded.ctx.home⟩ pkg opts |
    throw (IO.userError "invalid fixture release")
  let bytes ← IO.FS.readBinFile ("npmcli-libnpmpublish-test-1.0.0.tgz" : System.FilePath)
  let digest ← Digest.isolated .sha512 bytes
  let .ok subject := Provenance.subject release digest | throw (IO.userError "invalid fixture subject")
  let .ok () := Provenance.inspect subject bundle | throw (IO.userError "fixture subject mismatch")
  -- Inspecting the subject does not validate a signature. Only exercise
  -- the pure serializer on the fixed fixture alongside its tarball.
  let metadata := Json.obj [("_attachments", .obj [(release.filename, Publish.attachment bytes)])]
  return (Provenance.attach metadata release bundle).get "_attachments"

private def probe (input : Json) : IO Json := do
  let env := (input.get "env").fields.map fun (k, v) => (k, v.string?.getD "")
  let cwd := (← IO.currentDir).toString
  let ctx : Context := {cwd, home := cwd, appRoot := cwd, nodeExe := "node", env}
  let .ok parsed := CLI.Argv.parse ((input.get "args").items.filterMap Json.string?) |
    throw (IO.userError "invalid fixture arguments")
  let (cli, _) ← cliLayer ctx parsed.options
  let cfg := (({} : Layers).set .defaults (defaults ctx)).set .cli cli
  let loaded : Loaded := {ctx, config := cfg, paths := ⟨cwd, cwd⟩}
  let grant := (env.lookup "NPM_ID_TOKEN").map (Oidc.Grant.mk "fixture" "fixture-grant")
  let mut rows := #[]
  for pkg in (input.get "packages").items do
    let initial := ReleaseCheck.overlay cfg cfg pkg
    let settings := ReleaseCheck.overlay cfg initial pkg
    let count ← IO.mkRef (0 : Nat)
    let lookup : RegistryAPI.Run (Except (Option String) Bool) := do
      count.modify (· + 1)
      return match input.get "visibility" with
        | .bool b => .ok b
        | .obj fields => .error ((Json.obj fields).get "message").string?
        | _ => .error none
    let work := Attestation.automaticSettings env cfg settings grant lookup
    let (.ok selected, out) ← work.run.run {} | throw (IO.userError "unexpected lookup failure")
    let enabled := selected.flag "provenance"
    let file := selected.string "provenance-file"
    let plan := Registry.Attestation.plan false false enabled file
    let mode ← match plan with
      | .generate => pure "generate"
      | .supplied _ => pure "file"
      | .plain => pure "plain"
      | _ => throw (IO.userError "unexpected provenance plan")
    let mut data := Json.null
    if input.get "attachments" == .bool true then
      let .supplied path := plan | throw (IO.userError "expected supplied file")
      data ← attachments loaded pkg path
    rows := rows.push (Json.obj [
      ("name", pkg.get "name"), ("provenance", .bool enabled), ("mode", .str mode),
      ("provenanceFile", if file.isEmpty then .null else .str file),
      ("default", .bool ((cfg.find "provenance").any (·.1 == .defaults))),
      ("lookups", .num (← count.get)), ("diagnostic", .str out.errors), ("attachments", data)])
  return .arr rows.toList

def main : IO Unit := do
  let stream ← IO.getStdin
  repeat
    let line ← stream.getLine
    if line.isEmpty then break
    let .ok input := Json.parse line | throw (IO.userError "invalid option fixture")
    IO.println (← probe input).render
