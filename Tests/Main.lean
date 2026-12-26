import Tests.Placement
import Tests.Place
import Tests.OverrideSet
import Tests.Requirements
import Tests.Ideal
import Tests.IdealInput
import Tests.Solve
import Tests.Extensions
import Tests.Transform
import Tests.ModuleRules
import Tests.Patches
import Tests.Yarn
import Tests.Ci
import Tests.InstallDiff
import Tests.LockTree
import Tests.Transaction
import Tests.WriteGuard
import Tests.Replacement
import Tests.InstallSave
import Tests.Materialize
import Tests.Extract
import Tests.BinLinks
import Tests.SiblingBins
import Tests.Retention
import Tests.RegistrySource
import Tests.PatchApply
import Tests.PatchRollback
import Tests.PatchCatalog
import Tests.PatchSelection
import Tests.PatchCreate
import Tests.PatchRebase
import Tests.GlobalLayout
import Tests.Builtin
import Tests.Link
import Tests.Isolated
import Tests.BundlePayload
import Tests.Dependencies
import Tests.GitSource
import Tests.GitAttributes
import Tests.GitRemote
import Tests.GitModules
import Tests.GitBins
import Tests.GitHosted
import Tests.Paths
import Tests.Arborist
import Tests.DocumentCache
import Tests.GitPrepare
import Tests.Bundles
import Tests.Doctor
import Tests.Writer
import Tests.Extension
import Tests.Packlist
import Tests.DiffFiles
import Tests.Diff
import Tests.Archive
import Tests.Contents
import Tests.PackPlan
import Tests.Submit
import Tests.Deprecate
import Tests.DistTag
import Tests.Oidc
import Tests.OidcReuse
import Tests.Publish
import Tests.PublishManifest
import Tests.ReleaseCheck
import Tests.Publication
import Tests.Provenance
import Tests.Sigstore
import Tests.Attestation
import Tests.Unpublish
import Tests.Stage
import Tests.StageDownload
import Tests.Account
import Tests.Logout
import Tests.Membership
import Tests.Access
import Tests.Owner
import Tests.Trust
import Tests.Mfa
import Tests.Login
import Tests.WebMfa
import Tests.Token
import Tests.Profile
import Tests.Qr
import Tests.TwoFactor
import Tests.AuditReport
import Tests.AuditDiagnostic
import Tests.AuditBulk
import Tests.Advisory
import Tests.AuditGraph
import Tests.QuickAudit
import Tests.AuditRepair
import Tests.QueryVuln
import Tests.Signatures
import Tests.RegistrySignature
import Tests.SignatureTrust
import Tests.PackageUrl
import Tests.Outdated
import Tests.Search
import Tests.View
import Tests.Http
import Tests.Cache
import Tests.Integrity
import Tests.Pick
import Tests.Sbom
import Tests.Selector
import Tests.Explain
import Tests.Funding
import Tests.Api
import Tests.Listing
import Tests.Ls
import Tests.Graph
import Tests.Append
import Tests.Lockfile
import Lean
import Vnpm
import Tests.Argv
import Tests.Config
import Tests.Loading
import Tests.Usage
import Tests.DefinitionDoc
import Tests.Manual
import Tests.ExplainErrors
import Tests.UpdateNotifier
import Tests.ExitHandler
import Tests.Json
import Tests.Suggest
import Tests.HelpSearch
import Tests.Help
import Tests.Completion
import Tests.Workspaces
import Tests.ConfigRead
import Tests.Edit
import Tests.Auth
import Tests.Editor
import Tests.RegistryColors
import Tests.Spinner
import Tests.DisplayWrites
import Tests.Validation
import Tests.Launcher
import Tests.Trace
import Tests.TraceState
import Tests.Query
import Tests.Pkg
import Tests.Normalize
import Tests.Init
import Tests.WorkspaceUpdate
import Tests.Run
import Tests.DevEngines
import Tests.Process
import Tests.AllowScripts
import Tests.AllowScriptsUtils
import Tests.ErrorMessage
import Tests.Review
import Tests.ReviewFinish
import Tests.Build
import Tests.RootLifecycle
import Tests.ScriptReify
import Tests.ApiExecJob
import Tests.LinkedBuild
import Tests.LinkScripts
import Tests.InstallOptions
import Tests.Implicit
import Tests.Prepare
import Tests.Browse
import Tests.Npx
import Tests.ExecCommand
import Tests.ExecCache
import Tests.Interaction
import Tests.ExternalInit
import Tests.SemVer
import Tests.Range
import Tests.Spec
import Tests.Version
import Tests.Export
import Tests.Lifecycle

open Vnpm.CLI

-- Audit transitive dependencies of the claims made in the roadmap.
open Lean in
run_cmd do
  let allowed := [``propext, ``Classical.choice, ``Quot.sound]
  for decl in [``select_exact, ``select_sound, ``resolve_mem,
      ``Argv.stopped_suffix, ``Argv.delimiter, ``Argv.delimiter_suffix] do
    for dependency in ← collectAxioms decl do
      unless allowed.contains dependency do
        throwError "{decl} depends on unexpected axiom {dependency}"

-- Keep the named checks above and cover every new theorem reachable through Vnpm.
open Lean in
run_cmd do
  let allowed := [``propext, ``Classical.choice, ``Quot.sound]
  let env ← getEnv
  for (name, info) in env.constants do
    -- Private names begin with _private. Module ownership also covers
    -- auxiliary declarations and definitions outside the public namespace.
    let owned := match env.getModuleIdxFor? name with
      | some idx => (`Vnpm).isPrefixOf env.header.moduleNames[idx.toNat]!
      | none => false
    if (`Vnpm).isPrefixOf name || owned then
      if info.isAxiom then throwError "Unexpected project axiom {name}"
      if info.isTheorem || owned then
        for dependency in ← collectAxioms name do
          unless allowed.contains dependency do
            throwError "{name} depends on unexpected axiom {dependency}"

private def checkResolution (raw : String) (expected : Option String) : IO Unit := do
  let actual := resolve? raw
  unless actual == expected do
    throw <| IO.userError s!"{repr raw}: expected {repr expected}, got {repr actual}"

def main : IO Unit := do
  let keys := spellings.map Spelling.key
  unless catalog.length == 68 && keys.length == 124 && keys.eraseDups == keys do
    throw <| IO.userError "expected 68 commands and 56 aliases with distinct spellings"
  for e in spellings do
    checkResolution e.key (some e.target)

  -- npm test/lib/npm.js, 'aliases and typos' (name lookup only).
  for raw in ["thisisnotacommand", "", "birthday"] do
    checkResolution raw none
  for (raw, name) in [("it", "install-test"), ("installTe", "install-test"),
      ("access", "access"), ("auth", "owner")] do
    checkResolution raw (some name)

  -- Exact matches outrank abbreviations. "is" prefixes multiple aliases for install.
  for (raw, name) in [("i", "install"), ("install", "install"), ("install-cl", "ci"),
      ("installCi", "install-ci-test"), ("runS", "run"), ("v", "view")] do
    checkResolution raw (some name)
  for raw in ["install-", "installC", "is", "do", "ve", "Install", "--version", "安装"] do
    checkResolution raw none
  IO.println "Command resolution tests passed (68 commands, 56 aliases and edge cases)."
  Tests.Argv.run
  Tests.Config.run
  Tests.Loading.run
  Tests.Usage.run
  Tests.DefinitionDoc.run
  Tests.Manual.run
  Tests.ExplainErrors.run
  Tests.UpdateNotifier.run
  Tests.ExitHandler.run
  Tests.Json.run
  Tests.Suggest.run
  Tests.HelpSearch.run
  Tests.Help.run
  Tests.Completion.run
  Tests.Workspaces.run
  Tests.ConfigRead.run
  Tests.Edit.run
  Tests.Auth.run
  Tests.Editor.run
  Tests.RegistryColors.run
  Tests.Spinner.run
  Tests.DisplayWrites.run
  Tests.Validation.run
  Tests.Launcher.run
  Tests.Trace.run
  Tests.TraceState.run
  Tests.Query.run
  Tests.Pkg.run
  Tests.Normalize.run
  Tests.Init.run
  Tests.WorkspaceUpdate.run
  Tests.Run.run
  Tests.DevEngines.run
  Tests.Process.run
  Tests.AllowScripts.run
  Tests.AllowScriptsUtils.run
  Tests.ErrorMessage.run
  Tests.Review.run
  Tests.ReviewFinish.run
  Tests.Build.run
  Tests.RootLifecycle.run
  Tests.ScriptReify.run
  Tests.ApiExecJob.run
  Tests.LinkedBuild.run
  Tests.LinkScripts.run
  Tests.InstallOptions.run
  Tests.Implicit.run
  Tests.Prepare.run
  Tests.Browse.run
  Tests.Npx.run
  Tests.ExecCommand.run
  Tests.ExecCache.run
  Tests.Interaction.run
  Tests.ExternalInit.run
  Tests.Lockfile.run
  Tests.Graph.run
  Tests.Append.run
  Tests.Listing.run
  Tests.Ls.run
  Tests.Funding.run
  Tests.Api.run
  Tests.Explain.run
  Tests.Selector.run
  Tests.Sbom.run
  Tests.Pick.run
  Tests.Integrity.run
  Tests.Cache.run
  Tests.Http.run
  Tests.View.run
  Tests.Search.run
  Tests.Outdated.run
  Tests.Diff.run
  Tests.Doctor.run
  Tests.Bundles.run
  Tests.Placement.run
  Tests.Place.run
  Tests.OverrideSet.run
  Tests.Requirements.run
  Tests.Ideal.run
  Tests.IdealInput.run
  Tests.Solve.run
  Tests.Extensions.run
  Tests.Transform.run
  Tests.ModuleRules.run
  Tests.Patches.run
  Tests.Yarn.run
  Tests.Ci.run
  Tests.InstallDiff.run
  Tests.LockTree.run
  Tests.Transaction.run
  Tests.WriteGuard.run
  Tests.Replacement.run
  Tests.InstallSave.run
  Tests.Materialize.run
  Tests.Extract.run
  Tests.BinLinks.run
  Tests.SiblingBins.run
  Tests.Retention.run
  Tests.RegistrySource.run
  Tests.PatchApply.run
  Tests.PatchRollback.run
  Tests.PatchCatalog.run
  Tests.PatchSelection.run
  Tests.PatchCreate.run
  Tests.PatchRebase.run
  Tests.GlobalLayout.run
  Tests.Builtin.run
  Tests.Link.run
  Tests.Isolated.run
  Tests.BundlePayload.run
  Tests.Dependencies.run
  Tests.GitSource.run
  Tests.GitAttributes.run
  Tests.GitRemote.run
  Tests.GitModules.run
  Tests.GitBins.run
  Tests.GitHosted.run
  Tests.Paths.run
  Tests.Arborist.run
  Tests.DocumentCache.run
  Tests.GitPrepare.run
  Tests.DiffFiles.run
  Tests.Packlist.run
  Tests.Writer.run
  Tests.Extension.run
  Tests.Archive.run
  Tests.Contents.run
  Tests.PackPlan.run
  Tests.Submit.run
  Tests.Deprecate.run
  Tests.DistTag.run
  Tests.Oidc.run
  Tests.OidcReuse.run
  Tests.Publish.run
  Tests.PublishManifest.run
  Tests.ReleaseCheck.run
  Tests.Publication.run
  Tests.Provenance.run
  Tests.Sigstore.run
  Tests.Attestation.run
  Tests.Unpublish.run
  Tests.Stage.run
  Tests.StageDownload.run
  Tests.Account.run
  Tests.Logout.run
  Tests.Membership.run
  Tests.Access.run
  Tests.Owner.run
  Tests.Trust.run
  Tests.Mfa.run
  Tests.Login.run
  Tests.WebMfa.run
  Tests.Token.run
  Tests.Profile.run
  Tests.Qr.run
  Tests.TwoFactor.run
  Tests.AuditReport.run
  Tests.AuditDiagnostic.run
  Tests.AuditBulk.run
  Tests.Advisory.run
  Tests.AuditGraph.run
  Tests.QuickAudit.run
  Tests.AuditRepair.run
  Tests.QueryVuln.run
  Tests.Signatures.run
  Tests.RegistrySignature.run
  Tests.SignatureTrust.run
  Tests.PackageUrl.run
  Tests.SemVer.run
  Tests.Version.run
  Tests.Export.run
  Tests.Lifecycle.run
  Tests.Range.run
  Tests.Spec.run
