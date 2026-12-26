import Vnpm.Commands.PatchAdd
import Vnpm.Patch.Registration
import Vnpm.Runtime.PatchFiles

namespace Vnpm.PatchCommand

open Config CLI Vnpm.Runtime Patch.Selection Patch.Registration

def metadataOnly (loaded : Loaded) : Loaded :=
  let old := loaded.config.atSource .cli
  let flags := [("package-lock-only",Config.Value.flag true),("allow-unused-patches",.flag true),("audit",.flag false)]
  let next := {old with bindings := flags ++ old.bindings}
  {loaded with config := loaded.config.set .cli next}

def diagnostic (cfg : Layers) (e : Graph.Error) := commandError cfg e.code e.message

/-- Write the new patch before its registration. A renamed file remains
    available until the new lockfile is durable. -/
def saveWithSnapshot (loaded : Loaded) (doc : CommandDoc) (pkg : Package.Document)
    (change : Patch.Catalog.Change) (rel diff : String) (read : IO (Option String)) : PatchEdit.Run Result := do
  let root := loaded.paths.localPrefix
  let stale ← ExceptT.mk (pure ((Patch.Catalog.deletions root change).mapError (diagnostic loaded.config)))
  let policy ← ExceptT.mk (Reify.implicitPolicy loaded)
  let old ← ExceptT.mk (inspectPatch loaded.config read)
  let r ← applyChange loaded doc policy pkg change.keep [] [⟨rel,old,diff⟩]
  if r.exitCode != 0 then throw r
  if !stale.isEmpty then liftM (Transaction.withSession (α := Unit) root (retire · stale))
  return r

def save (loaded : Loaded) (doc : CommandDoc) (pkg : Package.Document)
    (change : Patch.Catalog.Change) (rel diff : String) : PatchEdit.Run Result :=
  saveWithSnapshot loaded doc pkg change rel diff (Transaction.read? loaded.paths.localPrefix rel)

def registration (loaded : Loaded) (r : Release) : Except Result String :=
  let cfg := loaded.config
  (filename loaded.paths.localPrefix (cfg.string "patches-dir") r).mapError (diagnostic cfg)

def finishCommit (loaded : Loaded) (doc : CommandDoc) (dir : System.FilePath) (r : Release)
    (diff : String) (m : Json) : PatchEdit.Run Result := do
  let cfg := loaded.config
  let root := loaded.paths.localPrefix
  let rel ← ExceptT.mk (pure (registration loaded r))
  let remove := !cfg.flag "keep-edit-dir"
  if remove && (Path.ancestors (Path.absolute root rel)).contains dir.toString then
    throw (commandError cfg "EPATCHUNSAFE" "Cannot remove an edit directory containing the registered patch")
  let pkg ← ExceptT.mk (readDocument cfg root)
  let changes := Patch.Registration.commit (Resolver.Patches.selectors pkg.content) r rel m
  let update := markerFor m r
  let result ← save (if update then metadataOnly loaded else loaded) doc pkg changes rel diff
  if remove then
    PatchEdit.guardDirectory loaded dir
    IO.FS.removeDirAll dir
  return report cfg result ("Patched " ++ r.key ++ " -> " ++ rel)

def commit (loaded : Loaded) (doc : CommandDoc) (arg : String) : IO Result := PatchEdit.result loaded do
  let cfg := loaded.config
  let dir := Path.absolute loaded.ctx.cwd arg
  let path := System.FilePath.mk dir
  let missing := commandError cfg "EPATCHNOEDITDIR" ("No package.json found in edit directory: " ++ dir)
  unless (← Transaction.kind path) == some .dir && (← Transaction.kind (path / "package.json")) == some .file do
    throw missing
  unless cfg.flag "keep-edit-dir" do PatchEdit.guardDirectory loaded path
  let some edited ← normalizedAt dir | throw missing
  let r := Release.mk (edited.text "name") (edited.text "version")
  if r.name.isEmpty || r.version.isEmpty then
    throw (commandError cfg "" ("Edit directory package.json is missing name or version: " ++ dir))
  let files ← PatchFiles.read path
  let m ← match files[Patch.Create.marker]? with
    | none => pure Json.null
    | some text => match Json.parse text with
      | .ok m => pure m
      | .error _ => throw (commandError cfg "EPATCHBADMARKER" ("invalid update marker in " ++ dir))
  let (original,notice) ← PatchEdit.download (← PatchEdit.client loaded) r
  let generated ← match Patch.Create.generate (PatchFiles.original original) files with
    | .error msg => throw (Reify.attach (commandError cfg "EPATCHFAILED" msg) notice)
    | .ok g => pure g
  let warn := Install.Command.warning cfg "patch"
  if generated.diff.isEmpty then
    let reason := if generated.manifestChanged then
        "only package.json changed in " ++ dir ++ ", which is not patchable; nothing to commit"
      else "no changes detected in " ++ dir ++ "; nothing to commit"
    return {stderr := notice ++ warn reason}
  let messages := notice ++ if generated.manifestChanged then
    warn "changes to package.json are not included in patches and were ignored" else ""
  -- Reification can emit its own diagnostics and script output immediately.
  liftM <| Script.diagnostic messages
  finishCommit loaded doc path r generated.diff m

end Vnpm.PatchCommand
