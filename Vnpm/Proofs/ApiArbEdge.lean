import Vnpm.Api.ArbEdge
import Vnpm.Proofs.Overrides

namespace Vnpm.Api.ArbEdge
open Graph ArbDecision

theorem follow_correct {α β : Type} (t : Tree α β) (key : α → String) (value : β → Json)
    (read : String → Bool) (scalar : ∀ v, follow read (value v) = value v) :
    follow read (t.encode key value) = value (t.run (read ∘ key)) := by
  induction t with
  | leaf v => exact scalar v
  | ask k yes no ih jh =>
    cases h : read (key k) <;> simp [Tree.encode,follow,Tree.run,Function.comp,h,ih,jh]

theorem wire_check (read : String → Bool) :
    follow read (rules.get "check") =
      (satisfaction.run (read ∘ Check.key)).json :=
  follow_correct satisfaction Check.key ResultOfCheck.json read (by intro v; cases v <;> rfl)

theorem wire_error (read : String → Bool) :
    follow read (rules.get "error") = (diagnosis.run read).json :=
  follow_correct diagnosis id Status.json read (by intro v; cases v <;> rfl)

theorem wire_reload (read : String → Bool) :
    follow read (rules.get "reload") = .str (reload.run read) :=
  follow_correct reload id Json.str read (by intro v; rfl)

theorem wire_constructor (read : String → Bool) :
    follow read (rules.get "init") = .str (constructor.run read) :=
  follow_correct constructor id Json.str read (by intro v; rfl)

theorem kind_flags (k : Kind) :
    (rules.get "kinds").get k.label = flags k ∧ k.label ∈ kinds.map Kind.label := by
  cases k <;> exact ⟨rfl,by decide⟩

theorem ordinary (read : Check → Bool) (off : read .overridden = false) :
    satisfied read = (read .sameName && read .attached && read .effective) ∧
      Check.bundled ∉ satisfaction.trace read := by
  cases name : read .sameName <;> cases src : read .attached <;>
    simp [satisfied,satisfaction,Tree.run,Tree.trace,off,name,src]

theorem selective (read : Check → Bool) (onRule : read .overridden = true)
    (outside : read .bundled = false) :
    satisfied read = (read .sameName && read .attached &&
      (read .effective || (read .original && !read .excluded))) := by
  simp [satisfied,satisfaction,Tree.run,onRule,outside]
  grind

theorem bundle (read : Check → Bool) (onRule : read .overridden = true)
    (inside : read .bundled = true) :
    satisfied read = (read .sameName && read .attached && read .original) ∧
      Check.effective ∉ satisfaction.trace read ∧ Check.excluded ∉ satisfaction.trace read := by
  cases name : read .sameName <;> cases src : read .attached <;>
    simp [satisfied,satisfaction,Tree.run,Tree.trace,onRule,inside,name,src]

/-- Connect the live policy to the solver using its three real validators.
    A changed spec is needed for the solver's raw-spec optimization. -/
theorem solver (d : Dependency) (o : Origin) (c : Candidate) (key : String)
    (changed : d.rawSpec ≠ d.spec) :
    let read : Check → Bool
      | .sameName => c.name == d.name
      | .effective => (d.validate o c).valid
      | .original => ({d with spec := d.rawSpec}.validate o c).valid
      | .excluded => ({d with spec := key}.validate o c).valid
      | .bundled => false
      | _ => true
    satisfied read = (d.constrained o c (some key) false).valid := by
  intro read
  rw [selective read rfl rfl]
  apply Bool.eq_iff_iff.mpr
  rw [Dependency.qualified_iff _ _ _ _ changed]
  by_cases name : c.name = d.name
  · simp [read,name]
  · simp [read,name,Dependency.validate]

theorem absent (d : Dependency) (top localChild : Bool) :
    let read := fun key : String => key == "optional" && d.kind.isOptional
    (diagnosis.run read).problem? = d.problem top localChild none ∧
      diagnosis.trace read = ["present","optional"] := by
  cases h : d.kind.isOptional <;>
    simp [diagnosis,Tree.run,Tree.trace,Status.problem?,Dependency.problem,h]

theorem present (d : Dependency) (top localChild valid conflict : Bool) :
    let localPeer := d.kind.isPeer && localChild && !top
    let read := fun k : String => k == "present" || (k == "localPeer" && localPeer) ||
      (k == "valid" && valid) || (k == "conflict" && conflict)
    (diagnosis.run read).problem? = d.problem top localChild (some ⟨valid && !conflict,[]⟩) := by
  dsimp only
  cases h : d.kind.isPeer && localChild && !top <;> cases valid <;> cases conflict <;>
    simp [diagnosis,Tree.run,Status.problem?,Dependency.problem,h]

theorem propagate_iff (read : String → Bool) :
    reload.run read = "propagate" ↔
      read "changed" = false ∧ read "hard" = false ∧ read "propagate" = true := by
  cases a : read "changed" <;> cases b : read "hard" <;> cases c : read "propagate" <;>
    simp [reload,Tree.run,a,b,c]

theorem init_iff (read : String → Bool) :
    constructor.run read = "" ↔
      ∀ k ∈ ["spec","type","workspace","name","from","accept"], read k = true := by
  simp [constructor,Tree.run]
  grind

end Vnpm.Api.ArbEdge
