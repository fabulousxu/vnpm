import Vnpm.Api.ArbNodeFlags
import Vnpm.Proofs.ApiArbEdge

namespace Vnpm.Api.ArbNodeFlags
open ArbDecision

theorem requireAll_run {α β : Type} (read : α → Bool) (keys : List α) (yes no : Tree α β) :
    (requireAll keys yes no).run read = if keys.all read then yes.run read else no.run read := by
  induction keys with
  | nil => rfl
  | cons key rest ih =>
    change (Tree.ask key (requireAll rest yes no) no).run read = _
    cases h : read key <;> simp [Tree.run,ih,h]

theorem alternatives_run {α β : Type} (read : α → Bool) (groups : List (List α)) (yes no : Tree α β) :
    (alternatives groups yes no).run read =
      if groups.any (·.all read) then yes.run read else no.run read := by
  induction groups with
  | nil => rfl
  | cons keys rest ih =>
    change (requireAll keys yes (alternatives rest yes no)).run read = _
    rw [requireAll_run,ih]
    cases h : keys.all read <;> simp [h]

theorem anyOf_run {α : Type} (read : α → Bool) (groups : List (List α)) :
    (anyOf groups).run read = groups.any (·.all read) := by
  rw [anyOf,alternatives_run]
  cases groups.any (·.all read) <;> rfl

theorem wire_any (read : String → Bool) (groups : List (List String)) :
    follow read ((anyOf groups).encode id Json.bool) = .bool (groups.any (·.all read)) := by
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  exact congrArg Json.bool (anyOf_run read groups)

theorem wire_omit (read : String → Bool) :
    follow read (rules.get "omit") = .bool (read "nonempty" &&
      (read "project" || read "workspace") && omitChecks.any (·.all read)) := by
  change follow read (shouldSkip.encode id Json.bool) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  change Json.bool (shouldSkip.run read) = _
  cases h : read "nonempty" <;> cases p : read "project" <;> cases w : read "workspace" <;>
    simp [shouldSkip,Tree.run,alternatives_run,anyOf_run,h,p,w]

def observations (f : Graph.Flags) (keys : List String) (project workspace : Bool) : String → Bool
  | "nonempty" => !keys.isEmpty
  | "project" => project
  | "workspace" => workspace
  | "peer" => f.peer
  | "dev" => f.dev
  | "optional" => f.optional
  | "devOptional" => f.devOptional
  | "hasPeer" => keys.contains "peer"
  | "hasOptional" => keys.contains "optional"
  | "hasDev" => keys.contains "dev"
  | _ => false

theorem omit_agrees (f : Graph.Flags) (keys : List String) (project workspace : Bool) :
    follow (observations f keys project workspace) (rules.get "omit") =
      .bool ((project || workspace) && Resolver.omitFlags f keys) := by
  rw [wire_omit]
  cases keys <;> simp [observations,omitChecks,Resolver.omitFlags,Bool.or_assoc,Bool.and_assoc]

theorem native_tree (t : Graph.Tree) (n : Graph.Node) (keys : List String)
    (top : Graph.Node) (found : Resolver.top? t n = some top) :
    follow (observations (t.flagsAt n.location) keys top.isRoot top.workspace) (rules.get "omit") =
      .bool (Resolver.shouldOmit t n keys) := by
  rw [omit_agrees]
  simp [Resolver.shouldOmit,found,Bool.and_comm]

theorem empty_lazy (read : String → Bool) (empty : read "nonempty" = false) :
    shouldSkip.trace read = ["nonempty"] := by simp [shouldSkip,Tree.trace,empty]

theorem project_test (read : String → Bool) :
    follow read (rules.get "project") = .bool (read "root" || read "target") := by
  change follow read (projectRoot.encode id Json.bool) = _
  simp [projectRoot,wire_any]

theorem workspace_excludes_root (read : String → Bool) (project : read "project" = true) :
    follow read (rules.get "workspace") = .str "no" ∧ workspace.trace read = ["project"] := by
  change follow read (workspace.encode id Json.str) = _ ∧ _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  simp [workspace,Tree.run,Tree.trace,project]

theorem reset_values (v : Bool) :
    (reset v).items = [.arr [.str "extraneous",.bool v],.arr [.str "dev",.bool v],
      .arr [.str "optional",.bool v],.arr [.str "devOptional",.bool v],.arr [.str "peer",.bool v]] := by rfl

theorem reject_arguments (args : List Json) : plan (.arr args) = .error invalid := by rfl

end Vnpm.Api.ArbNodeFlags
