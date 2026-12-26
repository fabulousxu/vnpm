import Vnpm.Commands.PatchCommit
import Vnpm.Runtime.PatchRebase

namespace Vnpm.PatchCommand

open Config CLI Vnpm.Runtime Patch.Selection Patch.Registration Resolver.Patches

def installedVersions (loaded : Loaded) (name : String) : IO (Option (List String)) := do
  let opts := {graphOptions loaded with root := loaded.paths.localPrefix}
  let lock : Lockfile.Options := {requested := (loaded.config.string "lockfile-version").toNat?}
  return (← loadVirtual opts lock).toOption.map (candidates · name)

def changes (loaded : Loaded) (doc : CommandDoc) (pkg : Package.Document) (entry : Selector)
    (r : Release) (versions : Option (List String)) (diff : String) : PatchEdit.Run Result := do
  let cfg := loaded.config
  if diff.isEmpty then
    throw (commandError cfg "EPATCHEMPTY" ("the patch no longer changes " ++ r.key ++
      "; remove it with \"npm patch rm\" instead"))
  let rel ← ExceptT.mk (pure (registration loaded r))
  let updated := rebase (selectors pkg.content) r rel entry versions
  let result ← save (metadataOnly loaded) doc pkg updated rel diff
  return report cfg result ("Updated " ++ entry.key ++ " -> " ++ r.key ++ " (" ++ rel ++ ")")

def stale (cfg : Layers) (name base cause : String) : Result :=
  let msg := "the existing patch no longer applies to its baseline " ++ name ++ "@" ++ base ++ "; rebase by hand"
  let code := "EPATCHBASE"
  let stderr := ScriptLog.line cfg "error" "code" code ++ logLines cfg "error" msg ++
    ScriptLog.line cfg "error" "cause" cause ++ exitLog cfg
  {exitCode := 1,errorCode := code,stderr,stdout := if cfg.flag "json" then jsonError code msg cause else ""}

def attempt (loaded : Loaded) (doc : CommandDoc) (pkg : Package.Document) (entry : Selector)
    (base : String) (r : Release) (versions : Option (List String)) : PatchEdit.Run Result := do
  let cfg := loaded.config
  let root := loaded.paths.localPrefix
  let rules := selectors pkg.content
  let _ ← ExceptT.mk (pure ((Patch.Rebase.validate rules entry base r).mapError (diagnostic cfg)))
  let cl ← PatchEdit.client loaded
  let (old,first) ← PatchEdit.download cl ⟨entry.name,base⟩
  let (next,second) ← PatchEdit.download cl r
  let notes := first ++ second
  let path := entry.path.string?.getD ""
  let absolute ← ExceptT.mk (pure ((validate root path).mapError (diagnostic cfg)))
  let patch ← match ← Patches.reader root path absolute with
    | .ok p => pure p
    | .error e =>
      if e.code == "EPATCHNOTFOUND" then
        let cause := "ENOENT: no such file or directory, open '" ++ absolute ++ "'"
        throw (Reify.attach (stale cfg entry.name base cause) notes)
      throw (Reify.attach (diagnostic cfg e) notes)
  let merged ← ExceptT.mk (PatchRebase.run cfg old next patch.content (Patch.Registration.marker entry))
  match merged with
  | .stale cause => throw (Reify.attach (stale cfg entry.name base cause) notes)
  | .merged diff =>
    let result : Except Result Result ← liftM (changes loaded doc pkg entry r versions diff).run
    match result with
    | .ok result | .error result => return Reify.attach result notes
  | .conflict files =>
    let dir ← PatchEdit.makeDirectory loaded r
    PatchEdit.populate cfg dir ⟨next.pkg,files⟩
    let line := "Patch did not apply cleanly to " ++ r.key ++ ".\nResolve the conflicts in: " ++
      dir.toString ++ "\n" ++ hint dir ++ "\n"
    return {stdout := line,stderr := notes}

def update (loaded : Loaded) (doc : CommandDoc) (arg : String) : IO Result := PatchEdit.result loaded do
  let cfg := loaded.config
  let pkg ← ExceptT.mk (readDocument cfg loaded.paths.localPrefix)
  let spec ← ExceptT.mk (pure (parse loaded arg))
  let entry ← ExceptT.mk (pure ((Patch.Selection.update (selectors pkg.content) spec).mapError (diagnostic cfg)))
  let path := entry.path.string?.getD ""
  let some base := baseline path |
    throw (commandError cfg "EPATCHBASE" ("cannot determine the version \"" ++ path ++
      "\" was authored against; rebase by hand"))
  let versions ← installedVersions loaded entry.name
  let to := cfg.string "to"
  let version ← ExceptT.mk (pure ((onto entry versions to).mapError (diagnostic cfg)))
  let r := Release.mk entry.name version
  let warning := Patch.Rebase.warning versions to r
  let notice := if warning.isEmpty then "" else Install.Command.warning cfg "patch" warning
  let result : Except Result Result ← liftM (attempt loaded doc pkg entry base r versions).run
  match result with
  | .ok result | .error result => return Reify.attach result notice

end Vnpm.PatchCommand
