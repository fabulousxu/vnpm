import Vnpm.Runtime.AuditGraph
import Vnpm.Proofs.AuditReport

namespace Vnpm.Audit

open Graph Registry

namespace Remedy

theorem nonregistry (opts : Pick.Options) (pack : Json) (vs : List String) (spec avoid : String)
    (h : target spec = none) : choose opts pack vs spec avoid = (.never,none) := by
  simp [choose,h]

theorem outside (opts : Pick.Options) (pack : Json) (spec : String) :
    alternative opts pack spec ≠ .normal := by
  simp only [alternative,Id.run]
  split <;> simp

theorem automatic (opts : Pick.Options) (pack : Json) (vs : List String) (raw avoid : String) :
    (choose opts pack vs raw avoid).1 = .normal ↔
      ∃ spec, target raw = some spec ∧ ∃ v ∈ vs,
        Ranges.matchesVersion (SemVer.Range.parse spec) v = true ∧
        Ranges.matchesVersion (Ranges.parse avoid) v = false := by
  cases h : target raw with
  | none => simp [choose,h]
  | some spec =>
    simp only [choose,h]
    by_cases hp : permitted spec avoid vs = true
    · simp [hp]
      simpa [permitted,List.any_eq_true,safe] using hp
    · simp [hp,outside]
      simpa [permitted,List.any_eq_true,safe] using hp

theorem unrestricted (opts : Pick.Options) (pack : Json) (spec : String) (h : opts.before = none) :
    window opts pack spec = none := by simp [window,h]

theorem needs_normal (opts : Pick.Options) (pack : Json) (vs : List String) (raw avoid : String)
    (b : Json) (h : (choose opts pack vs raw avoid).2 = some b) :
    (choose opts pack vs raw avoid).1 = .normal := by
  simp only [choose] at *
  split at h
  · contradiction
  · split at h
    · next found => simp [found]
    · contradiction

theorem no_relaxation (fix : Fix) : replace .normal fix = false := by cases fix <;> rfl

theorem unfixable (fix : Fix) (h : fix ≠ .never) : replace .never fix = true := by
  cases fix <;> first | rfl | contradiction

end Remedy

namespace Evidence

theorem retained (e : Evidence) (a : Advisory) :
    a ∈ e.trim.reasons ↔ a ∈ e.reasons ∧ ∃ n ∈ e.nodes, a.test n.version = true := by
  simp [trim,relevant,List.any_eq_true]

theorem new_hit (e : Evidence) (a : Advisory) (n : Node) :
    e.affected a n = true ↔ a.test n.version = true ∧ ∀ p ∈ e.nodes, p.location ≠ n.location := by
  simp [affected]

theorem classification (tree : Tree) (e : Evidence) :
    (e.finding tree).direct = true ↔
      ∃ n ∈ e.nodes, ∃ edge ∈ tree.edgesIn n.location, ∃ p, tree.node? edge.src = some p ∧
        (p.isRoot = true ∨ p.workspace = true) := by
  simp [finding,isDirect,List.any_eq_true,Option.any_eq_true]

theorem severity_bound (e : Evidence) (a : Advisory) (h : a ∈ e.reasons) :
    a.severity.rank ≤ e.severity.rank := by
  suffices aux : ∀ (xs : List Advisory) (s : Severity),
      (a ∈ xs ∨ a.severity.rank ≤ s.rank) →
      a.severity.rank ≤ (xs.foldl (fun u b => u.highest b.severity) s).rank from
    aux e.reasons .info (.inl h)
  intro xs
  induction xs with
  | nil => simp
  | cons x xs ih =>
    intro s hh
    apply ih
    simp only [List.mem_cons] at hh
    rw [Severity.max_rank]
    rcases hh with (rfl | mem) | le
    · exact .inr (Nat.le_max_right ..)
    · exact .inl mem
    · exact .inr (Nat.le_trans le (Nat.le_max_left ..))

end Evidence

namespace Analysis

theorem recorded (s : Analysis) (e : Evidence) : (s.put e).entries[e.name]? = some e := by simp [put]

theorem keep (s : Analysis) (e : Evidence) (name : String) (h : name ≠ e.name) :
    (s.put e).entries[name]? = s.entries[name]? := by
  simp [put,Std.HashMap.getElem?_insert,Ne.symm h]

theorem dependencies (s : Analysis) (p c : Evidence) (h : p.name ≠ c.name)
    (hp : s.entries[p.name]? = some p) (hc : s.entries[c.name]? = some c) :
    ((s.link p.name c.name).entries[p.name]?).any (·.via.contains c.name) = true ∧
    ((s.link p.name c.name).entries[c.name]?).any (·.effects.contains p.name) = true := by
  simp [link,hp,hc,h,put,Ne.symm h,insertOnce]
  simp [Std.HashMap.getElem_insert,Ne.symm h]
  constructor <;> split <;> simp_all

theorem contains_installed (s : Analysis) (e : Evidence) (n : Node)
    (h : s.entries[n.packageName]? = some e) (mem : n ∈ e.nodes) :
    s.vulnerable n = true := by
  have : e.nodes.any (fun old => old.location == n.location && old.version == n.version) = true := List.any_eq_true.mpr ⟨n,mem,by simp⟩
  simp [vulnerable,h,this]

theorem report_permutation (t : Tree) (s : Analysis) :
    (s.report t).findings.Perm (s.items.map (Evidence.finding t)) :=
  Report.preserves ..

end Analysis

end Vnpm.Audit

namespace Vnpm.Runtime.AuditGraph

theorem request_scope (groups : Audit.Bulk.Groups) (name : String) (target : Package.Spec.Request)
    (h : requested groups name = some target) : name ∈ groups ∧ target.name = some name := by
  unfold requested at h
  split at h
  · next yes => simp at yes h; subst target; exact ⟨yes.1.1,rfl⟩
  · contradiction

end Vnpm.Runtime.AuditGraph
