import Vnpm.Api.ArbCanonical
import Vnpm.Api.ArbIdealDamaged
import Vnpm.Api.ArbIdealLocator
import Vnpm.Api.ArbGlobalBin
import Vnpm.Api.ArbReifyGlobal
import Vnpm.Api.ArbIdealMissing
import Vnpm.Api.ArbAudit
import Vnpm.Api.ArbDedupe
import Vnpm.Api.ArbReportCalculator
import Vnpm.Api.Packument
import Vnpm.Api.ArbReportCache
import Vnpm.Api.ArbReportRange
import Vnpm.Api.ArbReportGraph
import Vnpm.Api.ArbReportChoice
import Vnpm.Api.ArbReportItem
import Vnpm.Api.ArbReportRequest
import Vnpm.Api.ArbReifyEntry
import Vnpm.Api.ArbReportInventory
import Vnpm.Api.ArbReifyPackages
import Vnpm.Api.ArbReifySweep
import Vnpm.Api.ArbReifyTrash
import Vnpm.Api.ArbReifyBuild
import Vnpm.Api.ArbReifyRestore
import Vnpm.Api.ArbReifyBundles
import Vnpm.Api.ArbReifyUnpack
import Vnpm.Api.ArbReifyNode
import Vnpm.Api.ArbReifyExtract
import Vnpm.Api.ArbReifyContents
import Vnpm.Api.ArbReifyPatch
import Vnpm.Api.ArbReifyLink
import Vnpm.Api.ArbReifySparse
import Vnpm.Api.ArbReifyPath
import Vnpm.Api.ArbReifyRetire
import Vnpm.Api.ArbReifySave
import Vnpm.Api.ArbReifyFinish
import Vnpm.Api.ArbReifyLinked
import Vnpm.Api.ArbReifyTrees
import Vnpm.Api.ArbIsolatedTree
import Vnpm.Api.ArbIsolatedKey
import Vnpm.Api.ArbIsolatedGraph
import Vnpm.Api.ArbRebuildScript
import Vnpm.Api.ArbReifyFailure
import Vnpm.Api.ArbBinLinks
import Vnpm.Api.ArbBinFile
import Vnpm.Api.ArbBinCheck
import Vnpm.Api.ArbRebuildQueue
import Vnpm.Api.ArbRebuildSet
import Vnpm.Api.ArbRebuildScope
import Vnpm.Api.ArbIdealEntry
import Vnpm.Api.ArbIdealExtract
import Vnpm.Api.ArbIdealFetch
import Vnpm.Api.ArbIdealBuild
import Vnpm.Api.ArbIdealLinks
import Vnpm.Api.ArbIdealPlacement
import Vnpm.Api.ArbIdealPeers
import Vnpm.Api.ArbIdealEdge
import Vnpm.Api.ArbIdealCandidate
import Vnpm.Api.ArbIdealManifest
import Vnpm.Api.ArbIdealInflate
import Vnpm.Api.ArbIdealTasks
import Vnpm.Api.ArbIdealRequests
import Vnpm.Api.ArbIdealReport
import Vnpm.Api.ArbIdealAdd
import Vnpm.Api.ArbIdealUpdates
import Vnpm.Api.ArbIdealProblems
import Vnpm.Api.ArbIdealFlags
import Vnpm.Api.ArbIdealInit
import Vnpm.Api.ArbIdealQueue
import Vnpm.Api.ArbIdealExtensions
import Vnpm.Api.ArbIdealFinish
import Vnpm.Api.ArbIdealChecks
import Vnpm.Api.ArbIdealSettings
import Vnpm.Api.ArbInstallChecks
import Vnpm.Api.ArbActual
import Vnpm.Api.ArbActualPaths
import Vnpm.Api.ArbVirtual
import Vnpm.Api.ArbVirtualEdges
import Vnpm.Api.ArbWorkspaceDisk
import Vnpm.Api.ArbManifest
import Vnpm.Api.ArbWorkspaceMap
import Vnpm.Api.ArbWorkspaceSet
import Vnpm.Api.ArbConstructor
import Vnpm.Api.ArbReview
import Vnpm.Api.ArbScriptPolicy
import Vnpm.Api.ArbScriptIdentity
import Vnpm.Api.ArbInstallScripts
import Vnpm.Api.ArbPackumentCache
import Vnpm.Api.ArbSignals
import Vnpm.Api.ArbPlace
import Vnpm.Api.ArbPlacePrune
import Vnpm.Api.ArbPlaceConflict
import Vnpm.Api.ArbPlacement
import Vnpm.Api.ArbDiffTree
import Vnpm.Api.ArbDiffScope
import Vnpm.Api.ArbDiffAction
import Vnpm.Api.ArbIsolated
import Vnpm.Api.ArbRealpath
import Vnpm.Api.ArbTracker
import Vnpm.Api.ArbQueryNotices
import Vnpm.Api.ArbQueryUpdates
import Vnpm.Api.ArbQueryMatch
import Vnpm.Api.ArbQueryPlan
import Vnpm.Api.ArbLink
import Vnpm.Api.ArbNodeRoot
import Vnpm.Api.ArbNodeMove
import Vnpm.Api.ArbNodeData
import Vnpm.Api.ArbNodeRelations
import Vnpm.Api.ArbNodeDeps
import Vnpm.Api.ArbNodeOverrides
import Vnpm.Api.ArbNodeBins
import Vnpm.Api.ArbNodeExplain
import Vnpm.Api.ArbNodeBundle
import Vnpm.Api.ArbNodeInfo
import Vnpm.Api.ArbNodeFlags
import Vnpm.Api.ArbDependencies
import Vnpm.Api.ArbLockSave
import Vnpm.Api.ArbLockCommit
import Vnpm.Api.ArbLegacyWrite
import Vnpm.Api.ArbLockFormat
import Vnpm.Api.ArbLockEdge
import Vnpm.Api.ArbLockLoad
import Vnpm.Api.ArbHiddenLock
import Vnpm.Api.ArbLockDocument
import Vnpm.Api.ArbLegacyLock
import Vnpm.Api.ArbLockMeta
import Vnpm.Api.ArbYarn
import Vnpm.Api.ArbTreeCheck
import Vnpm.Api.ArbPrintable
import Vnpm.Api.ArbEdge
import Vnpm.Api.ArbOverrides
import Vnpm.Api.ArbFlags
import Vnpm.Api.ArbPeerSets
import Vnpm.Api.ArbOptional
import Vnpm.Api.ArbGather
import Vnpm.Api.ArbNesting
import Vnpm.Api.ArbPatchFile
import Vnpm.Api.ArbPatches
import Vnpm.Api.ArbRegistry
import Vnpm.Api.ArbIdentity
import Vnpm.Api.ArbValidity
import Vnpm.Api.ArbAge
import Vnpm.Api.ArbResolution
import Vnpm.Api.ArbLockSpec
import Vnpm.Api.ArbSpec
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

namespace Vnpm.Api.ArbPure

/-- The blocking transport may issue only pure queries. In particular
    even the two Arborist digest operations require a different port. -/
def handlers : List (String × (Json → Result)) := [
  ("arb.canonical",ArbCanonical.stringify),
  ("arb.idealDamaged",ArbIdealDamaged.plan),
  ("arb.idealLocator",ArbIdealLocator.plan),
  ("arb.globalBin",ArbGlobalBin.plan),
  ("arb.reifyGlobal",ArbReifyGlobal.plan),
  ("arb.idealMissing",ArbIdealMissing.plan),
  ("arb.audit",ArbAudit.plan),
  ("arb.dedupe",ArbDedupe.plan),
  ("arb.reportCalculator",ArbReportCalculator.plan),
  ("arb.reportDocument",Packument.plan),
  ("arb.reportCache",ArbReportCache.plan),
  ("arb.reportRange",ArbReportRange.plan),
  ("arb.reportGraph",ArbReportGraph.plan),
  ("arb.reportChoice",ArbReportChoice.plan),
  ("arb.reportItem",ArbReportItem.plan),
  ("arb.reportRequest",ArbReportRequest.plan),
  ("arb.reifyEntry",ArbReifyEntry.plan),
  ("arb.reportInventory",ArbReportInventory.plan),
  ("arb.reifyPackages",ArbReifyPackages.plan),
  ("arb.reifySweep",ArbReifySweep.plan),
  ("arb.reifyTrash",ArbReifyTrash.plan),
  ("arb.reifyBuild",ArbReifyBuild.plan),
  ("arb.reifyRestore",ArbReifyRestore.plan),
  ("arb.reifyBundles",ArbReifyBundles.plan),
  ("arb.reifyUnpack",ArbReifyUnpack.plan),
  ("arb.reifyNode",ArbReifyNode.plan),
  ("arb.reifyExtract",ArbReifyExtract.plan),
  ("arb.reifyContents",ArbReifyContents.plan),
  ("arb.reifyPatch",ArbReifyPatch.plan),
  ("arb.reifyLink",ArbReifyLink.plan),
  ("arb.reifySparse",ArbReifySparse.plan),
  ("arb.reifyPath",ArbReifyPath.plan),
  ("arb.reifyRetire",ArbReifyRetire.plan),
  ("arb.reifySave",ArbReifySave.plan),
  ("arb.reifyFinish",ArbReifyFinish.plan),
  ("arb.reifyLinked",ArbReifyLinked.plan),
  ("arb.reifyTrees",ArbReifyTrees.plan),
  ("arb.isolatedTree",ArbIsolatedTree.plan),
  ("arb.isolatedKey",ArbIsolatedKey.plan),
  ("arb.isolatedGraph",ArbIsolatedGraph.plan),
  ("arb.rebuildScript",ArbRebuildScript.plan),
  ("arb.reifyFailure",ArbReifyFailure.plan),
  ("arb.binLinks",ArbBinLinks.plan),
  ("arb.binFile",ArbBinFile.plan),
  ("arb.binCheck",ArbBinCheck.plan),
  ("arb.rebuildQueue",ArbRebuildQueue.plan),
  ("arb.rebuildSet",ArbRebuildSet.plan),
  ("arb.rebuildScope",ArbRebuildScope.plan),
  ("arb.idealEntry",ArbIdealEntry.plan),
  ("arb.idealExtract",ArbIdealExtract.plan),
  ("arb.idealFetch",ArbIdealFetch.plan),
  ("arb.idealBuild",ArbIdealBuild.plan),
  ("arb.idealLinks",ArbIdealLinks.plan),
  ("arb.idealPlacement",ArbIdealPlacement.plan),
  ("arb.idealPeers",ArbIdealPeers.plan),
  ("arb.idealEdge",ArbIdealEdge.plan),
  ("arb.idealCandidate",ArbIdealCandidate.plan),
  ("arb.idealManifest",ArbIdealManifest.plan),
  ("arb.idealInflate",ArbIdealInflate.plan),
  ("arb.idealTasks",ArbIdealTasks.plan),
  ("arb.idealRequests",ArbIdealRequests.plan),
  ("arb.idealReport",ArbIdealReport.plan),
  ("arb.idealAdd",ArbIdealAdd.plan),
  ("arb.idealUpdates",ArbIdealUpdates.plan),
  ("arb.idealProblems",ArbIdealProblems.plan),
  ("arb.idealFlags",ArbIdealFlags.plan),
  ("arb.idealInit",ArbIdealInit.plan),
  ("arb.idealQueue",ArbIdealQueue.plan),
  ("arb.idealExtensions",ArbIdealExtensions.plan),
  ("arb.idealFinish",ArbIdealFinish.plan),
  ("arb.idealChecks",ArbIdealChecks.plan),
  ("arb.idealSettings",ArbIdealSettings.plan),
  ("arb.installChecks",ArbInstallChecks.plan),
  ("arb.actual",ArbActual.plan),
  ("arb.actualPaths",ArbActualPaths.plan),
  ("arb.virtual",ArbVirtual.plan),
  ("arb.virtualEdges",ArbVirtualEdges.plan),
  ("arb.workspaceDisk",ArbWorkspaceDisk.plan),
  ("arb.manifest",ArbManifest.plan),
  ("arb.workspaceMap",ArbWorkspaceMap.plan),
  ("arb.workspaceSet",ArbWorkspaceSet.plan),
  ("arb.constructor",ArbConstructor.plan),
  ("arb.review",ArbReview.plan),
  ("arb.scriptPolicy",ArbScriptPolicy.plan),
  ("arb.scriptIdentity",ArbScriptIdentity.plan),
  ("arb.installScripts",ArbInstallScripts.plan),
  ("arb.packumentCache",ArbPackumentCache.plan),
  ("arb.signals",ArbSignals.plan),
  ("arb.place",ArbPlace.plan),
  ("arb.placePrune",ArbPlacePrune.plan),
  ("arb.placeConflict",ArbPlaceConflict.plan),
  ("arb.placement",ArbPlacement.plan),
  ("arb.diffTree",ArbDiffTree.plan),
  ("arb.diffScope",ArbDiffScope.plan),
  ("arb.diffAction",ArbDiffAction.plan),
  ("arb.isolated",ArbIsolated.plan),
  ("arb.realpath",ArbRealpath.plan),
  ("arb.tracker",ArbTracker.plan),
  ("arb.queryNotices",ArbQueryNotices.plan),
  ("arb.queryUpdates",ArbQueryUpdates.plan),
  ("arb.queryMatch",ArbQueryMatch.plan),
  ("arb.queryPlan",ArbQueryPlan.plan),
  ("arb.link",ArbLink.plan),
  ("arb.nodeRoot",ArbNodeRoot.plan),
  ("arb.nodeMove",ArbNodeMove.plan),
  ("arb.nodeData",ArbNodeData.plan),
  ("arb.nodeRelations",ArbNodeRelations.plan),
  ("arb.nodeDeps",ArbNodeDeps.plan),
  ("arb.nodeOverrides",ArbNodeOverrides.plan),
  ("arb.nodeBins",ArbNodeBins.plan),
  ("arb.nodeExplain",ArbNodeExplain.plan),
  ("arb.nodeBundle",ArbNodeBundle.plan),
  ("arb.nodeInfo",ArbNodeInfo.plan),
  ("arb.nodeFlags",ArbNodeFlags.plan),
  ("arb.dependencies",ArbDependencies.plan),
  ("arb.lockSave",ArbLockSave.plan),
  ("arb.lockCommit",ArbLockCommit.plan),
  ("arb.legacyWrite",ArbLegacyWrite.plan),
  ("arb.lockFormat",ArbLockFormat.plan),
  ("arb.lockEdge",ArbLockEdge.plan),
  ("arb.lockLoad",ArbLockLoad.plan),
  ("arb.hiddenLock",ArbHiddenLock.plan),
  ("arb.lockDocument",ArbLockDocument.plan),
  ("arb.legacyLock",ArbLegacyLock.plan),
  ("arb.lockMeta",ArbLockMeta.plan),
  ("arb.yarn",ArbYarn.plan),
  ("arb.treeCheck",ArbTreeCheck.plan),
  ("arb.printable",ArbPrintable.plan),
  ("arb.edge",ArbEdge.plan),
  ("arb.overrides",ArbOverrides.plan),
  ("arb.flags",ArbFlags.plan),
  ("arb.peerSets",ArbPeerSets.plan),
  ("arb.optional",ArbOptional.plan),
  ("arb.gather",ArbGather.plan),
  ("arb.nesting",ArbNesting.plan),
  ("arb.patchFile",ArbPatchFile.plan),
  ("arb.patches",ArbPatches.plan),
  ("arb.registry",ArbRegistry.plan),
  ("arb.identity",ArbIdentity.plan),
  ("arb.validity",ArbValidity.plan),
  ("arb.age",ArbAge.plan),
  ("arb.resolution",ArbResolution.plan),
  ("arb.lockSpec",ArbLockSpec.plan),
  ("arb.spec",ArbSpec.plan),
  ("arb.inventory",ArbInventory.plan),
  ("arb.debug",ArbDebug.plan),
  ("arb.caseMap",ArbCaseMap.plan),
  ("arb.paths",ArbPaths.plan),
  ("arb.changes",ArbChanges.plan),
  ("arb.transform",ArbTransform.plan),
  ("arb.loader",ArbLoader.plan),
  ("arb.discovery",ArbDiscovery.plan),
  ("arb.apply",ArbApply.plan),
  ("arb.match",ArbMatch.plan),
  ("arb.selectors",ArbSelectors.plan)]

def dispatch (method : String) (data : Json) : Result :=
  match handlers.lookup method with
  | some run => run data
  | none => .error unknown

end Vnpm.Api.ArbPure
