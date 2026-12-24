import Vnpm.Proofs.PeerReport
import Vnpm.Runtime.PeerFailure
import Vnpm.Resolver.Peers

namespace Vnpm.Graph.PeerReport

private theorem accumulated {α : Type} (step : Nat → α → Nat) (cost : α → Nat)
    (mono : ∀ n x, n ≤ step n x) (large : ∀ n x, cost x ≤ step n x)
    (xs : List α) (n : Nat) :
    n ≤ xs.foldl step n ∧ ∀ x ∈ xs, cost x ≤ xs.foldl step n := by
  induction xs generalizing n with
  | nil => simp
  | cons x xs ih =>
    have rest := ih (step n x)
    constructor
    · exact Nat.le_trans (mono n x) rest.1
    · intro y mem
      rcases List.mem_cons.mp mem with rfl | tail
      · exact Nat.le_trans (large n y) rest.1
      · exact rest.2 y tail

theorem incoming_width (t : Tree) (loc : String) : (t.edgesIn loc).length ≤ width t := by
  unfold Tree.edgesIn
  cases h : t.incoming[loc]? with
  | none => exact Nat.zero_le _
  | some edges =>
    have mem := Std.HashMap.mem_toList_iff_getElem?_eq_some.mpr h
    exact (accumulated (α := String × List Edge) (fun n kv => max n kv.2.length)
      (fun kv => kv.2.length) (fun _ _ => Nat.le_max_left ..) (fun _ _ => Nat.le_max_right ..)
      t.incoming.toList 0).2 (loc,edges) mem

theorem depth_bound (ts : List Tree) (t : Tree) (mem : t ∈ ts) :
    t.nodes.size + 2 * width t < fullDepth ts := by
  have size := (accumulated (α := Tree) (fun n q => n + q.nodes.size + 2 * width q)
    (fun q => q.nodes.size + 2 * width q) (by intros; omega) (by intros; omega) ts 0).2 t mem
  exact Nat.lt_succ_of_le size

/-- No incoming row gets summarized while expanding up to one step
    per distinct node, including the one-edge explicit witness case. -/
theorem full_reasons (ts : List Tree) (t : Tree) (mem : t ∈ ts)
    (loc : String) (via : Option Edge) (used : Nat) (within : used ≤ t.nodes.size) :
    (reasons t loc via).take (limit (fullDepth ts - used)) = reasons t loc via ∧
    summary t ((reasons t loc via).drop (limit (fullDepth ts - used))) = "" := by
  have bound := depth_bound ts t mem
  have enough : (reasons t loc via).length ≤ limit (fullDepth ts - used) := by
    unfold limit
    cases via with
    | some edge =>
      simp only [reasons, List.length_cons, List.length_nil]
      omega
    | none =>
      have small := Nat.le_trans (List.length_filter_le Explain.retained (t.edgesIn loc))
        (incoming_width t loc)
      simp only [reasons]
      omega
  exact ⟨List.take_of_length_le enough, (overflow_iff ..).mpr enough⟩

end Vnpm.Graph.PeerReport

namespace Vnpm.Resolver.Candidate

open Graph

theorem rejected_sources (g : Group) (e : Edge) (parent : Option Edge) (current : Node) :
    ∃ c, reject g e parent current = .conflict c ∧
      c.edge = e ∧ c.current = current ∧ c.parent = parent ∧ c.source = g.source ∧
      c.explanation.terminal.current = some (PeerReport.node g.tree current none {} 4) ∧
      c.explanation.file.edge = PeerReport.edge g.tree e c.explanation.depth ∧
      c.explanation.file.currentEdge = parent.map (fun p => PeerReport.edge g.tree p c.explanation.depth) ∧
      g.tree.nodes.size + 2 * PeerReport.width g.tree < c.explanation.depth := by
  refine ⟨_, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, ?_⟩
  exact PeerReport.depth_bound [g.tree] g.tree (by simp)

end Vnpm.Resolver.Candidate

namespace Vnpm.CLI.PeerReport

open Graph.PeerReport

theorem rejected_status (cfg : Config.Layers) (summary : String) (strict : Bool)
    (r : Report) (pub : Publication) :
    (failure cfg summary strict r pub).exitCode = 1 ∧
    (failure cfg summary strict r pub).errorCode = "ERESOLVE" := by
  exact ⟨rfl, rfl⟩

theorem silent_rejection (cfg : Config.Layers) (summary : String) (strict : Bool)
    (r : Report) (pub : Publication) (quiet : cfg.string "loglevel" = "silent") :
    (failure cfg summary strict r pub).stderr = "" := by
  cases pub <;> simp [failure, exitLog, logLines, displayLevel, quiet]

theorem failed_json (cfg : Config.Layers) (summary reason : String) (strict : Bool)
    (r : Report) (json : cfg.flag "json" = true) :
    (failure cfg summary strict r (.failed reason)).stdout =
      jsonError "ERESOLVE" summary (description r strict cfg.logColor 4) := by
  simp [failure, json, detail]

theorem saved_detail (cfg : Config.Layers) (summary reason path : String) (strict : Bool) (r : Report) :
    (failure cfg summary strict r (.saved path)).errorDetails =
      (failure cfg summary strict r (.failed reason)).errorDetails ++
      [("", "\n\nFor a full report see:\n" ++ Config.redact path)] := by
  rfl

end Vnpm.CLI.PeerReport
