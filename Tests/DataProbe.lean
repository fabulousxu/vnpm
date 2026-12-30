import Lean.Data.Json
import Vnpm.Data.Collate
import Vnpm.Config.Ini
import Vnpm.Config.Input
import Tests.AllowScripts
import Tests.ApprovalProbe
import Tests.DisplayWrites
import Tests.Manual
import Tests.ReifyOutputProbe
import Tests.ErrorMessage
import Tests.UserPrompts
import Tests.ExplainErrors
import Tests.UpdateNotifier
import Tests.ExitHandler
import Tests.Outdated
import Tests.Qr
import Tests.AuditReport
import Tests.AuditDiagnostic
import Tests.Signatures
import Tests.PackageUrl
import Tests.RegistrySignature
import Tests.Advisory
import Vnpm.Registry.TokenCreate
import Tests.Review
import Tests.Placement
import Tests.Place
import Tests.OverrideSet
import Tests.Requirements
import Tests.Ideal
import Tests.IdealInput
import Tests.Solve
import Tests.Extensions
import Tests.Transform
import Tests.Patches
import Tests.Yarn
import Tests.Ci
import Tests.InstallDiff
import Tests.Isolated
import Tests.RegistrySource
import Tests.PatchApply
import Tests.PatchCreate
import Tests.LockTree
import Tests.Dependencies
import Vnpm.CLI.Display
import Tests.GitSource
import Tests.GitAttributes
import Tests.GitHosted
import Tests.Paths
import Tests.Arborist
import Tests.Doctor
import Tests.Writer
import Tests.Packlist
import Tests.DiffFiles
import Tests.Diff
import Tests.ArchiveProbe
import Tests.Contents
import Vnpm.Data.Pattern
import Vnpm.Data.Display
import Tests.FetchProbe
import Tests.Submit
import Tests.Publish
import Tests.PublishManifest
import Tests.Provenance
import Tests.Sigstore
import Tests.CacheProbe
import Tests.IntegrityProbe
import Tests.PickProbe
import Tests.SelectorProbe
import Tests.RelationProbe
import Vnpm.Graph.Funding
import Tests.TreeProbe
import Tests.GraphProbe
import Tests.LockProbe
import Tests.CreateProbe
import Tests.Npx
import Tests.ExecCommand
import Tests.Interaction
import Vnpm.Package.License
import Vnpm.Package.Normalize
import Tests.SpecProbe
import Tests.EnvironmentProbe
import Tests.Spinner
import Tests.SemVerProbe
import Vnpm.Data.Inspect
import Vnpm.Data.JsonError
import Vnpm.Data.Json
import Vnpm.CLI.Suggest
import Vnpm.Runtime.Workspaces
import Tests.WorkspaceProbe
import Vnpm.Package.Query

private def interpolate (input : String) : Lean.Json := Id.run do
  let .ok doc := Vnpm.Json.parse input | return .null
  let value := doc.text "input"
  let env := (doc.get "env").fields.map fun (name,v) => (name,v.string?.getD "")
  let reads := (Vnpm.Config.Interpolation.split value).toList.filterMap fun
    | .text _ => none
    | .field key _ _ => some key
  return Lean.toJson [Lean.toJson (Vnpm.Config.interpolate env value),
      Lean.toJson (Vnpm.Config.interpolate [] value), Lean.toJson reads]

private def proxyRules (input : String) : Lean.Json := Id.run do
  let .ok (.arr [.str raw, .str skip]) := Vnpm.Json.parse input | return .null
  let some url := Vnpm.Registry.Address.parse raw | return .null
  let cfg := Vnpm.Config.Layers.set {} .cli {bindings := [("noproxy", .text skip)]}
  return .bool (Vnpm.Registry.Proxy.bypass (Vnpm.Registry.Proxy.settings cfg []) url)

private def query (input : String) : Lean.Json := Id.run do
  let .ok spec := Vnpm.Json.parse input | return .null
  let data := spec.get "data"
  let result := match spec.text "action" with
    | "read" =>
      let keys := (spec.get "keys").items.filterMap Vnpm.Json.string?
      (Vnpm.Package.Query.read data keys (spec.get "unwrap" == Vnpm.Json.bool true)).map Vnpm.Package.Query.asJson
    | kind =>
      let value := if kind == "delete" then none else some (spec.get "value")
      Vnpm.Package.Query.write data (spec.text "key") value (spec.get "force" == Vnpm.Json.bool true)
  match result with
  | .ok j => return Lean.toJson ["ok", j.render]
  | .error err => return Lean.toJson ["error", err.code, err.message]

private def workspaceSelection (input : String) : IO Lean.Json := do
  let .ok spec := Vnpm.Json.parse input | throw (IO.userError "invalid request")
  let root := spec.text "root"
  let filters := (spec.get "filters").items.filterMap Vnpm.Json.string?
  let request : Vnpm.Workspaces.Selection :=
    ⟨root, spec.text "cwd", filters, spec.get "include" == Vnpm.Json.bool true⟩
  let .ok pkg ← Vnpm.Runtime.readPackage root | throw (IO.userError "invalid root fixture")
  match ← Vnpm.Runtime.selectMembers request pkg with
  | .ok items => return Lean.toJson (← items.mapM Tests.WorkspaceProbe.entry)
  | .error (.noneFound msg) => return Lean.toJson ["", msg]
  | .error (.config msg) => return Lean.toJson [Vnpm.Workspaces.configCode msg, msg]
  | .error (.duplicate msg) => return Lean.toJson ["EDUPLICATEWORKSPACE", msg]
  | .error err => throw (IO.userError (reprStr err))

private def inspectJson (s : String) : Lean.Json :=
  match Vnpm.Json.parse s with
  | .error _ => .null
  | .ok j => Lean.toJson [j.render, j.render "  "]

def main (args : List String) : IO Unit := do
  if let ["gitEncodingRows",name] := args then return ← Tests.GitAttributes.mapping name
  let stdin ← IO.getStdin
  let .ok doc := Lean.Json.parse (← stdin.readToEnd) | throw <| IO.userError "invalid input"
  let .ok inputs := Lean.fromJson? (α := Array String) doc | throw <| IO.userError "expected strings"
  if args == ["registrySignature"] then
    IO.println (Lean.Json.arr (← inputs.mapM Tests.RegistrySignature.probe)).compress
    return
  if args == ["updateNotifier"] then
    IO.println (Lean.Json.arr (← inputs.mapM Tests.UpdateNotifier.probe)).compress
    return
  if args == ["exitHandler"] then
    IO.println (Lean.Json.arr (← inputs.mapM Tests.ExitHandler.probe)).compress
    return
  if args == ["npx"] then
    IO.println (Lean.Json.arr (← inputs.mapM Tests.Npx.probe)).compress
    return
  if args == ["isolated"] then
    IO.println (Lean.Json.arr (← inputs.mapM Tests.Isolated.probe)).compress
    return
  if args == ["tarWriter"] then
    IO.println (Lean.Json.arr (← inputs.mapM Tests.Writer.probe)).compress
    return
  if args == ["packlist"] then
    IO.println (Lean.Json.arr (← inputs.mapM Tests.Packlist.probe)).compress
    return
  if args == ["contents"] then
    IO.println (Lean.Json.arr (← inputs.mapM Tests.Contents.check)).compress
    return
  if args == ["gunzip"] then
    IO.println (Lean.Json.arr (← inputs.mapM Tests.ArchiveProbe.gunzip)).compress
    return
  if args == ["archive"] then
    IO.println (Lean.Json.arr (← inputs.mapM Tests.ArchiveProbe.check)).compress
    return
  if args == ["diffFiles"] then
    IO.println (Lean.Json.arr (← inputs.mapM Tests.DiffFiles.check)).compress
    return
  if args == ["publishManifest"] then
    IO.println (Lean.Json.arr (← inputs.mapM Tests.PublishManifest.check)).compress
    return
  if args == ["sigstore"] then
    IO.println (Lean.Json.arr (← inputs.mapM Tests.Sigstore.probe)).compress
    return
  if args == ["provenance"] then
    IO.println (Lean.Json.arr (← inputs.mapM Tests.Provenance.probe)).compress
    return
  if args == ["publish"] then
    IO.println (Lean.Json.arr (← inputs.mapM Tests.Publish.check)).compress
    return
  if args == ["submit"] then
    IO.println (Lean.Json.arr (← inputs.mapM Tests.Submit.check)).compress
    return
  if args == ["packageRead"] then
    IO.println (Lean.Json.arr (← inputs.mapM Tests.FetchProbe.packageRead)).compress
    return
  if args == ["fetch"] then
    IO.println (Lean.Json.arr (← inputs.mapM Tests.FetchProbe.check)).compress
    return
  if args == ["cache"] then
    IO.println (Lean.Json.arr (← inputs.mapM Tests.CacheProbe.check)).compress
    return
  if args == ["integrity"] then
    IO.println (Lean.Json.arr (← inputs.mapM Tests.IntegrityProbe.check)).compress
    return
  if args == ["extensionHash"] then
    IO.println (Lean.Json.arr (← inputs.mapM Tests.Ci.file)).compress
    return
  if args == ["idealDisk"] then
    IO.println (Lean.Json.arr (← inputs.mapM Tests.IdealInput.check)).compress
    return
  if args == ["solve"] then
    IO.println (Lean.Json.arr (← inputs.mapM Tests.Solve.probe)).compress
    return
  if args == ["transform"] then
    IO.println (Lean.Json.arr (← inputs.mapM Tests.Transform.probe)).compress
    return
  if args == ["extensions"] then
    IO.println (Lean.Json.arr (← inputs.mapM Tests.Extensions.probe)).compress
    return
  if args == ["actual"] then
    IO.println (Lean.Json.arr (← inputs.mapM Tests.TreeProbe.actual)).compress
    return
  if args == ["virtual"] then
    IO.println (Lean.Json.arr (← inputs.mapM Tests.TreeProbe.virtual)).compress
    return
  if args == ["lockSave"] then
    IO.println (Lean.Json.arr (← inputs.mapM Tests.LockProbe.save)).compress
    return
  if args == ["lock"] then
    IO.println (Lean.Json.arr (← inputs.mapM Tests.LockProbe.run)).compress
    return
  if args == ["envViews"] then
    IO.println (Lean.Json.arr (← inputs.mapM Tests.EnvironmentProbe.views)).compress
    return
  if args == ["env"] then
    IO.println (Lean.Json.arr (← inputs.mapM Tests.EnvironmentProbe.run)).compress
    return
  if args == ["workspaceDisk"] then
    IO.println (Lean.Json.arr (← inputs.mapM Tests.WorkspaceProbe.disk)).compress
    return
  if args == ["workspaces"] then
    IO.println (Lean.Json.arr (← inputs.mapM workspaceSelection)).compress
    return
  let inspect ← match args with
    | ["json"] => pure inspectJson
    | ["manifestJson"] => pure fun s =>
      match Vnpm.ManifestJson.parse s with
      | .error _ => .null
      | .ok j => Lean.toJson [j.render, j.render "  "]
    | ["spinner"] => pure Tests.Spinner.probe
    | ["agentTemplates"] => pure Tests.EnvironmentProbe.agentTemplates
    | ["logLimit"] => pure Tests.EnvironmentProbe.logLimit
    | ["winPaths"] => pure Tests.EnvironmentProbe.winPaths
    | ["posixParents"] => pure Tests.EnvironmentProbe.posixParents
    | ["winParents"] => pure Tests.EnvironmentProbe.winParents
    | ["winDrives"] => pure Tests.EnvironmentProbe.winDrives
    | ["winFields"] => pure Tests.EnvironmentProbe.winFields
    | ["defaultPaths"] => pure Tests.EnvironmentProbe.defaultPaths
    | ["ini"] => pure fun s =>
      let doc := Vnpm.Config.Ini.decode s
      Lean.toJson [(Vnpm.Json.obj doc.entries).render, Vnpm.Config.Ini.encode doc]
    | ["iniResult"] => pure fun s =>
      let doc := Vnpm.Config.Ini.decode s
      match doc.sparse.error with
      | some msg => .arr #[.bool false, .str msg]
      | none => .arr #[.bool true, .str (Vnpm.Json.obj doc.entries).render, .str (Vnpm.Config.Ini.encode doc)]
    | ["patterns"] => pure fun s => Id.run do
      let .ok (.arr [.str pat, .str text]) := Vnpm.Json.parse s | return .null
      match Vnpm.Pattern.parse pat with
      | .ok expr => return .bool (Vnpm.Pattern.test expr text)
      | .error msg => return .str msg
    | ["displayBytes"] => pure fun s => Lean.toJson [Vnpm.Display.bytes (s.toNat?.getD 0),
        Vnpm.Display.bytes (s.toNat?.getD 0) false]
    | ["displayRelative"] => pure fun s => .str (Vnpm.Display.relative 1700000000000
        (1700000000000 + s.toInt?.getD 0))
    | ["query"] => pure query
    | ["semver"] => pure Tests.SemVerProbe.parseVersions
    | ["semverOrder"] => pure Tests.SemVerProbe.compareVersions
    | ["semverInc"] => pure Tests.SemVerProbe.increments
    | ["semverRange"] => pure Tests.SemVerProbe.ranges
    | ["semverRelations"] => pure Tests.RelationProbe.relations
    | ["selectors"] => pure Tests.SelectorProbe.select
    | ["platformChecks"] => pure Tests.PickProbe.platform
    | ["diffPatch"] => pure Tests.Diff.patchProbe
    | ["doctor"] => pure Tests.Doctor.probe
    | ["workspacePaths"] => pure Tests.Paths.probe
    | ["workspacePatterns"] => pure Tests.WorkspaceProbe.patterns
    | ["workspaceVirtual"] => pure Tests.WorkspaceProbe.virtual
    | ["arboristOptions"] => pure Tests.Arborist.probe
    | ["arboristSwitches"] => pure Tests.Arborist.switches
    | ["arboristInventory"] => pure Tests.Arborist.inventory
    | ["gitHosted"] => pure Tests.GitHosted.probe
    | ["gitRefs"] => pure Tests.GitSource.probe
    | ["gitNames"] => pure Tests.GitSource.names
    | ["gitCheckout"] => pure Tests.GitAttributes.probe
    | ["gitIdent"] => pure Tests.GitAttributes.identProbe
    | ["gitEncoding"] => pure Tests.GitAttributes.encodingProbe
    | ["packPatterns"] => pure Tests.Packlist.patterns
    | ["displayControl"] => pure fun s => Lean.Json.str (Vnpm.CLI.Display.format s)
    | ["utf8Lossy"] => pure Tests.DiffFiles.decode
    | ["proxyRules"] => pure proxyRules
    | ["pick"] => pure Tests.PickProbe.check
    | ["pickOrder"] => pure Tests.PickProbe.order
    | ["registryManifest"] => pure Tests.PickProbe.registryManifest
    | ["asciiOrder"] => pure (fun s =>
      Lean.toJson ((Vnpm.Collate.sortBy (s.splitOn "\n").zipIdx Prod.fst).map Prod.snd))
    | ["interpolation"] => pure interpolate
    | ["ciInfo"] => pure Tests.Interaction.probe
    | ["ciAgent"] => pure Tests.Interaction.agentProbe
    | ["execCommand"] => pure Tests.ExecCommand.probe
    | ["create"] => pure Tests.CreateProbe.check
    | ["license"] => pure (Lean.toJson ∘ Vnpm.Package.License.valid)
    | ["normalize"] => pure fun text => Id.run do
      let .ok d := Vnpm.Json.parse text | return .null
      return Lean.toJson [(Vnpm.Package.Normalize.common d true).render,
        (Vnpm.Package.Normalize.withBins d).render]
    | ["nfkdBlock"] => pure Tests.SpecProbe.nfkdBlock
    | ["nfkdText"] => pure Tests.SpecProbe.nfkdText
    | ["lowerBlock"] => pure Tests.SpecProbe.lowerBlock
    | ["lowerText"] => pure (Lean.Json.str ∘ Vnpm.JS.lower)
    | ["packageName"] => pure Tests.SpecProbe.name
    | ["funding"] => pure fun text => Id.run do
      let .ok j := Vnpm.Json.parse text | return .null
      return .arr #[.str (Vnpm.Graph.Funding.normalize j).render, .bool (Vnpm.Graph.Funding.valid j)]
    | ["declarations"] => pure Tests.GraphProbe.dependencies
    | ["depValid"] => pure Tests.GraphProbe.valid
    | ["slotPair"] => pure Tests.TreeProbe.slotPair
    | ["tree"] => pure Tests.TreeProbe.check
    | ["placement"] => pure Tests.Placement.check
    | ["place"] => pure Tests.Place.check
    | ["relations"] => pure Tests.Placement.relations
    | ["flags"] => pure Tests.TreeProbe.withFlags
    | ["overrides"] => pure Tests.TreeProbe.overridden
    | ["overrideSet"] => pure Tests.OverrideSet.check
    | ["overridePaths"] => pure Tests.OverrideSet.paths
    | ["optionalSets"] => pure Tests.Requirements.check
    | ["ideal"] => pure Tests.Ideal.check
    | ["patchRules"] => pure Tests.Patches.probe
    | ["yarn"] => pure Tests.Yarn.probe
    | ["ci"] => pure Tests.Ci.probe
    | ["cidr"] => pure fun s => Lean.toJson (Vnpm.Cidr.parse s)
    | ["auditReport"] => pure Tests.AuditReport.probe
    | ["auditError"] => pure Tests.AuditDiagnostic.probe
    | ["signatures"] => pure Tests.Signatures.probe
    | ["packageUrl"] => pure Tests.PackageUrl.probe
    | ["advisory"] => pure Tests.Advisory.probe
    | ["qr"] => pure Tests.Qr.probe
    | ["tokenIds"] => pure fun s => Id.run do
      let .ok values := Vnpm.Json.parse s | return .null
      let rows := values.items.map fun key => some (Vnpm.Json.obj [("key",key)])
      let .ok marked := Vnpm.Registry.Token.entries rows | return .null
      return Lean.toJson (marked.map (·.text "id"))
    | ["installDiff"] => pure Tests.InstallDiff.probe
    | ["registrySource"] => pure Tests.RegistrySource.probe
    | ["patchApply"] => pure Tests.PatchApply.probe
    | ["patchCreate"] => pure Tests.PatchCreate.probe
    | ["lockTree"] => pure Tests.LockTree.probe
    | ["installOutput"] => pure Tests.InstallDiff.output
    | ["dependencyEdits"] => pure Tests.Dependencies.edits
    | ["savedRanges"] => pure Tests.Dependencies.ranges
    | ["registrySpec"] => pure Tests.SpecProbe.registrySpec
    | ["spec"] => pure Tests.SpecProbe.full
    | ["scriptIdentity"] => pure Tests.AllowScripts.probe
    | ["allowScripts"] => pure Tests.AllowScripts.resolution
    | ["approvalWriter"] => pure Tests.ApprovalProbe.probe
    | ["displayOutput"] => pure Tests.DisplayWrites.probe
    | ["manual"] => pure Tests.Manual.probe
    | ["reifyOutput"] => pure Tests.ReifyOutputProbe.probe
    | ["errorMessage"] => pure Tests.ErrorMessage.probe
    | ["userPrompts"] => pure Tests.UserPrompts.probe
    | ["explainErrors"] => pure Tests.ExplainErrors.probe
    | ["outdated"] => pure Tests.Outdated.probe
    | ["installEvents"] => pure Tests.Review.probe
    | ["scriptEnv"] => pure Tests.EnvironmentProbe.scriptEnv
    | ["shellQuote"] => pure (Lean.Json.str ∘ Vnpm.Lifecycle.quoteArg)
    | ["semverCoerce"] => pure Tests.SemVerProbe.coercions
    | ["inspect"] => pure fun input => Id.run do
      let .ok v := Vnpm.Json.parse input | return .null
      return Lean.toJson [Vnpm.Inspect.value (some v), Vnpm.Inspect.value (some v) true,
        Vnpm.Inspect.asString v]
    | ["jsonErrorContext"] => pure (fun s =>
      let (pos, msg) := Vnpm.JsonError.original s
      Lean.Json.arr #[Lean.toJson pos, .str msg, .str (Vnpm.JsonError.describe s)])
    | ["jsonError"] => pure fun s => Lean.toJson [Vnpm.JsonError.describe s false, Vnpm.JsonError.describe s]
    | ["suggest"] => pure fun raw => Lean.Json.str (Vnpm.CLI.Suggest.hints raw .null)
    | ["distance"] => pure (fun s =>
      let parts := s.splitOn "\n"
      Lean.toJson (Vnpm.CLI.Suggest.distance (Vnpm.Utf16.units (parts.headD ""))
        (Vnpm.Utf16.units (parts.tail.headD ""))))
    | _ => throw <| IO.userError "expected probe mode"
  IO.println (Lean.Json.arr (inputs.map inspect)).compress
