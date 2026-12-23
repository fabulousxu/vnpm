import Vnpm.Api.ArbScriptIdentity
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbScriptIdentity
open ArbDecision Lifecycle

theorem source_insert (read : String → Bool) :
    follow read (rules.get "insert") =
      .bool (read "text" && read "present" && read "fresh") := by
  change follow read (insert.encode id Json.bool) = _
  simp [insert,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem link_sources (read : String → Bool) :
    follow read (rules.get "fallback") =
      .bool (read "absent" && read "outside" && read "links" && read "iterable") := by
  change follow read (fallback.encode id Json.bool) = _
  simp [fallback,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem delegate_name (read : String → Bool) :
    follow read (rules.get "delegate") =
      .bool (read "unknown" && read "store" && read "empty") := by
  change follow read (delegate.encode id Json.bool) = _
  simp [delegate,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem link_identity (read : String → Bool) :
    follow read (rules.get "consensus") =
      .bool (read "registry" && read "named" && read "agrees") := by
  change follow read (consensus.encode id Json.bool) = _
  simp [consensus,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem live_store (s : ScriptIdentity.Subject) :
    (s.inStore || inStore [s.ctx.base,s.rootReal] [s.path,s.realpath]) =
      ScriptIdentity.store s := by
  simp [inStore,ScriptIdentity.store]

theorem root_witness (roots paths : List String) :
    inStore roots paths = true ↔ ∃ root ∈ roots, ∃ path ∈ paths,
      path.startsWith (Config.Path.absolute root "node_modules/.store" ++ "/") = true := by
  simp [inStore]

theorem known_source (read : String → Bool) (known : read "absent" = false) :
    fallback.trace read = ["absent"] := by
  simp [fallback,anyOf,alternatives,requireAll,Tree.trace,known]

theorem alias_priority (read : String → Bool) (alias : read "alias" = true)
    (target : read "target" = true) (reg : read "targetRegistry" = true) :
    follow read (rules.get "identity") = .str "alias" ∧
      identity.trace read = ["alias","target","targetRegistry"] := by
  change follow _ (identity.encode id Json.str) = _ ∧ _
  rw [ArbEdge.follow_correct identity id Json.str read (by intro; rfl)]
  simp [identity,requireAll,Tree.run,Tree.trace,alias,target,reg]

def fields (s : ScriptIdentity.Subject) : String → Bool
  | "explicit" => true
  | "positive" => s.registry
  | "store" => ScriptIdentity.store s
  | "empty" => s.edges.isEmpty
  | "links" => !s.links.isEmpty
  | "all" => s.links.all (·.registry)
  | _ => false

theorem registry_node (s : ScriptIdentity.Subject) :
    follow (fields s) (rules.get "registry") = .bool (ScriptIdentity.registryNode s) := by
  change follow _ (registry.encode id Json.bool) = _
  rw [ArbEdge.follow_correct registry id Json.bool _ (by intro; rfl)]
  cases h : s.registry <;>
    simp [fields,registry,Tree.run,ScriptIdentity.registryNode,ArbNodeFlags.anyOf_run,h,Bool.and_assoc]

theorem not_registry (read : String → Bool) (known : read "explicit" = true)
    (no : read "positive" = false) (external : read "store" = false) :
    registry.trace read = ["explicit","positive","store"] ∧ registry.run read = false := by
  simp [registry,Tree.trace,Tree.run,anyOf,alternatives,requireAll,known,no,external]

theorem exact_check (input : String) :
    plan (.arr [.str "exact",.str input]) =
      .ok (.bool ((input.splitOn "||").all fun item => (SemVer.valid (SemVer.trim item)).isSome)) := by
  rfl

end Vnpm.Api.ArbScriptIdentity
