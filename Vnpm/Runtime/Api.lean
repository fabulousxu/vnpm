import Vnpm.Runtime.ApiWire
import Vnpm.Runtime.ApiTrust
import Vnpm.Api.PackSteps
import Vnpm.Api.PackInput
import Vnpm.Api.DiffFormat
import Vnpm.Api.DiffSource
import Vnpm.Api.PackRemote
import Vnpm.Api.Packument
import Vnpm.Api.PackPick
import Vnpm.Api.PackRegistry
import Vnpm.Api.FundingTree
import Vnpm.Runtime.ApiFunding
import Vnpm.Api.TreeOptions
import Vnpm.Api.Membership
import Vnpm.Api.HttpReply
import Vnpm.Api.Stream
import Vnpm.Api.Access
import Vnpm.Api.Search
import Vnpm.Api.Version
import Vnpm.Api.Document
import Vnpm.Api.Withdraw
import Vnpm.Api.PublishBuild
import Vnpm.Api.ExecLookup
import Vnpm.Runtime.ApiExec
import Vnpm.Api.ExecLock
import Vnpm.Api.ExecMatch
import Vnpm.Api.ExecSearch
import Vnpm.Runtime.ApiExecCache
import Vnpm.Runtime.ApiConfigRoot
import Vnpm.Api.ConfigExport
import Vnpm.Api.ConfigSave
import Vnpm.Api.ConfigAuthError
import Vnpm.Api.ArbCanonical
import Vnpm.Api.ArbInventory
import Vnpm.Api.ArbDebug
import Vnpm.Api.ArbCaseMap
import Vnpm.Api.ArbPaths
import Vnpm.Api.ArbChanges
import Vnpm.Api.ArbTransform
import Vnpm.Api.ArbLoader
import Vnpm.Api.ArbDiscovery
import Vnpm.Api.ArbApply
import Vnpm.Api.ArbMatch
import Vnpm.Api.ArbSelectors
import Vnpm.Runtime.Digest
import Vnpm.Api.ConfigAgent
import Vnpm.Api.ConfigSelection
import Vnpm.Api.ConfigProjection
import Vnpm.Api.ConfigCatalog
import Vnpm.Api.ConfigHelp
import Vnpm.Api.ConfigDefinition
import Vnpm.Api.ConfigAuth
import Vnpm.Api.ConfigCredential
import Vnpm.Api.ConfigLoad
import Vnpm.Api.ConfigNotice
import Vnpm.Api.ConfigStore
import Vnpm.Api.ConfigField
import Vnpm.Api.ConfigType
import Vnpm.Api.ConfigText
import Vnpm.Api.Hook

namespace Vnpm.Runtime.Api

open Vnpm.Api

def dispatch (method : String) (data : Json) : IO Result :=
  match method with
  | "fund.normalizeFunding" => pure (Funding.plan data)
  | "registry.stream" => pure (Stream.plan data)
  | "registry.failure" => pure (HttpReply.failure data)
  | "registry.report" => pure (HttpReply.report data)
  | "registry.redirect" => pure (HttpReply.redirect data)
  | "registry.plan" => pure (Transport.plan data)
  | "document.read" => pure (Document.read data)
  | "document.write" => pure (Document.write data)
  | "version.plan" => pure (Version.plan data)
  | "version.coerce" => pure (Version.coerce data)
  | "version.permission" => pure (Version.permission data)
  | "config.discover" => ApiConfigRoot.discover data
  | "config.project" => pure (ConfigRoot.project data)
  | "config.save" => pure (ConfigSave.plan data)
  | "arb.canonical" => pure (ArbCanonical.stringify data)
  | "arb.inventory" => pure (ArbInventory.plan data)
  | "arb.debug" => pure (ArbDebug.plan data)
  | "arb.caseMap" => pure (ArbCaseMap.plan data)
  | "arb.paths" => pure (ArbPaths.plan data)
  | "arb.retire" => do
    let .arr [.str dir,.str base,.str path] := data | return .error invalid
    let hash ← measure .sha1 path.toUTF8
    return .ok (.str (ArbPaths.retire dir base hash.digest))
  | "arb.changes" => pure (ArbChanges.plan data)
  | "arb.transform" => pure (ArbTransform.plan data)
  | "arb.loader" => pure (ArbLoader.plan data)
  | "arb.discovery" => pure (ArbDiscovery.plan data)
  | "arb.apply" => pure (ArbApply.plan data)
  | "arb.match" => pure (ArbMatch.plan data)
  | "arb.selectors" => pure (ArbSelectors.plan data)
  | "arb.canonicalHash" => do
    match ArbCanonical.stringify data with
    | .ok (.str text) => return .ok (.str (← measure .sha512 text.toUTF8).render)
    | other => return other
  | "config.authError" => pure (ConfigAuthError.plan data)
  | "config.agent" => pure (ConfigAgent.plan data)
  | "config.selection" => pure (ConfigSelection.plan data)
  | "config.projection" => pure (ConfigProjection.plan data)
  | "config.catalog" => pure (ConfigCatalog.plan data)
  | "config.help" => pure (ConfigHelp.plan data)
  | "config.definition" => pure (ConfigDefinition.plan data)
  | "config.auth" => pure (ConfigAuth.check data)
  | "config.moves" => pure (ConfigAuth.moves data)
  | "config.credential" => pure (ConfigCredential.plan data)
  | "config.export" => pure (ConfigExport.plan data)
  | "config.environment" => pure (ConfigLoad.environment data)
  | "config.exclusive" => pure (ConfigLoad.exclusive data)
  | "config.register" => pure (ConfigLoad.register data)
  | "config.global" => pure (ConfigLoad.global data)
  | "config.flags" => pure (ConfigNotice.flags data)
  | "config.unknown" => pure (ConfigNotice.unknown data)
  | "config.store" => pure (ConfigStore.plan data)
  | "config.fields" => pure (ConfigField.plan data)
  | "config.mask" => pure (ConfigType.mask data)
  | "config.semver" => pure (ConfigType.version data)
  | "config.descriptions" => pure (ConfigType.descriptions data)
  | "config.replace" => pure (ConfigText.replacements data)
  | "config.list" => pure (ConfigText.scripts data)
  | "exec.bin" => pure (ExecLookup.choose data)
  | "exec.request" => pure ((ExecMatch.parse data).map ExecMatch.describe)
  | "exec.initial" => pure (ExecSearch.initial data)
  | "exec.prepare" => ApiExecCache.prepare data
  | "exec.record" => pure (ExecCache.record data)
  | "exec.add" => pure (ExecCache.addition data)
  | "exec.confirm" => pure (ExecCache.confirm data)
  | "exec.reply" => pure (ExecCache.reply data)
  | "exec.lookup" => pure (ExecSearch.lookup data)
  | "exec.find" => pure (ExecMatch.choose data)
  | "exec.actual" => ApiFunding.load data ExecMatch.actual
  | "exec.lockCheck" => pure (ExecLock.check data)
  | "exec.lockStart" => pure (ExecLock.initial data)
  | "exec.lockInspect" => pure (ExecLock.inspect data)
  | "exec.paths" => pure (ExecLookup.paths data)
  | "exec.required" => pure (ExecPolicy.start data)
  | "exec.review" => ApiExec.review data
  | "exec.plan" => pure (ExecRun.plan data)
  | "exec.ciKeys" => pure (if data == .null then .ok (.arr (Exec.markers.map Json.str)) else .error invalid)
  | "exec.ci" => pure (ExecRun.platform data)
  | "exec.prompt" => pure (ExecRun.prompt data)
  | "exec.manifest" => ApiExec.manifest data
  | "publish.ciFields" => pure (PublishBuild.keys data)
  | "publish.permission" => pure (PublishBuild.permission data)
  | "publish.statement" => pure (PublishBuild.statement data)
  | "publish.receipt" => pure (PublishBuild.confirm data)
  | "publish.inspect" => pure (PublishProof.checkInput data)
  | "publish.plan" => pure ((Submission.plan data).map Submission.Plan.json)
  | "withdraw.start" => pure (Withdraw.start data)
  | "withdraw.plan" => pure (Withdraw.plan data)
  | "withdraw.remove" => pure (Withdraw.remove data)
  | "pack.merge" => pure ((PackClaims.plan data).map PackClaims.Plan.sri)
  | "pack.attestationRoute" => pure (PackAttest.route data)
  | "pack.attestations" => ApiTrust.attestations data
  | "pack.signatures" => ApiTrust.signatures data
  | "pack.registry" => pure (PackRegistry.plan data)
  | "pack.pick" => pure (PackPick.plan data)
  | "pack.document" => pure (Packument.plan data)
  | "pack.remote" => pure (PackRemote.plan data)
  | "pack.git" => pure (PackGit.plan data)
  | "pack.route" => pure (PackRemote.route data)
  | "pack.follow" => pure (PackFetch.resolved data)
  | "pack.lookup" => pure (PackFetch.lookup data)
  | "pack.miss" => pure (PackFetch.miss data)
  | "pack.begin" => ApiStore.beginCache data
  | "pack.check" => ApiPack.check data
  | "pack.retry" => pure (PackSteps.retry data)
  | "pack.phases" => pure (PackSteps.phases data)
  | "pack.steps" => pure (PackSteps.plan data)
  | "diff.input" => pure (DiffSource.input data)
  | "diff.transfer" => pure (DiffSource.resolve data)
  | "diff.route" => pure (DiffTarball.route data)
  | "diff.text" => pure (DiffFormat.classify data)
  | "diff.format" => pure (DiffFormat.format data)
  | "pack.input" => pure (PackInput.plan data)
  | "pack.plan" => pure (Pack.plan data)
  | "pack.manifest" => ApiPack.manifest data
  | "hook.env" => pure (Hook.plan data)
  | "version.inspect" => pure (Version.inspect data)
  | "version.command" => pure (Version.command data)
  | "version.steps" => pure (Version.steps data)
  | "search.plan" => pure (Search.plan data)
  | "access.plan" => pure (Access.plan data)
  | "membership.plan" => pure (Membership.plan data)
  | "arborist.prepare" => pure (TreeOptions.prepare data)
  | "fund.read" => ApiFunding.load data
  | "fund.readTree" => pure (Funding.Tree.run data)
  | "fund.isValidFunding" => pure (Funding.validate data)
  | _ => pure (.error unknown)

def receive (stdin : IO.FS.Stream) : IO (Except Error (String × Json)) := do
  let mut raw := ByteArray.empty
  -- Each non-EOF read consumes at least one byte.
  for _ in [:limit+1] do
    let part ← stdin.read 65536
    if part.isEmpty then return decode raw
    if raw.size + part.size > limit then return .error tooLarge
    raw := raw ++ part
  return .error tooLarge

def main : IO UInt32 := do
  let result ← match ← receive (← IO.getStdin) with
    | .ok (method,data) => dispatch method data
    | .error e => pure (.error e)
  let stdout ← IO.getStdout
  stdout.write (encode result)
  stdout.flush
  return 0

end Vnpm.Runtime.Api
