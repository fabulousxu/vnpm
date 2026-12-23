import Vnpm.Api.ArbReportChoice
import Vnpm.Proofs.ApiPackPick
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbReportChoice
open ArbDecision Registry Audit

theorem wire_route (read : String → Bool) :
    follow read (rules.get "route") = .str
      (if read "restricted" then if read "registry" then "choose" else "never" else "normal") := by
  change follow read (route.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  simp [route,Tree.run]

theorem wire_limited (read : String → Bool) :
    follow read (rules.get "limited") =
      .bool (read "cutoff" && read "included") := by
  change follow read (limited.encode id Json.bool) = _
  simp [limited,ArbNodeFlags.wire_any]

theorem wire_blocked (read : String → Bool) :
    follow read (rules.get "blocked") =
      .bool (read "missing" || read "avoid") := by
  change follow read (blocked.encode id Json.bool) = _
  simp [blocked,ArbNodeFlags.wire_any]

theorem in_range (read : String → Bool) (ok : read "restricted" = false) :
    route.trace read = ["restricted"] ∧ follow read (rules.get "route") = .str "normal" := by
  simp [wire_route,route,Tree.trace,ok]

theorem force_policy (opts : Pick.Options) (avoid : String) :
    (policy .force opts avoid).before = none ∧ (policy .force opts avoid).avoidStrict = true ∧
    (policy .force opts avoid).avoid = avoid := by exact ⟨rfl,rfl,rfl⟩

theorem lift_window (opts : Pick.Options) (avoid : String) :
    policy .unrestricted opts avoid = {policy .window opts avoid with before := none} := by rfl

theorem resolution (stage : Stage) (doc : Json) (spec avoid : String) (opts : Pick.Options) (pkg : Json) :
    (∃ edit, issue stage doc spec avoid opts = .arr [.bool true,edit,pkg]) ↔
      Pick.pick doc spec (policy stage opts avoid) = .ok pkg :=
  PackPick.accepted_output doc (policy stage opts avoid) spec pkg

theorem refusal (stage : Stage) (doc : Json) (spec avoid : String) (opts : Pick.Options) (e : Pick.Error)
    (fail : Pick.pick doc spec (policy stage opts avoid) = .error e) :
    ∃ edit, issue stage doc spec avoid opts = .arr [.bool false,edit,
      PackPick.failure doc (policy stage opts avoid) spec e] :=
  PackPick.no_denied_output doc (policy stage opts avoid) spec e fail

theorem no_alternative (doc : Json) (spec avoid : String) (opts : Pick.Options) (e : Pick.Error)
    (fail : Pick.pick doc spec (policy .force opts avoid) = .error e) :
    Remedy.alternative (policy .window opts avoid) doc spec = .never := by
  simp [Remedy.alternative,Id.run,policy] at fail ⊢
  simp [fail,pure]

theorem forced_alternative (doc : Json) (spec avoid : String) (opts : Pick.Options) (pkg edit : Json)
    (ok : issue .force doc spec avoid opts = .arr [.bool true,edit,pkg]) :
    Remedy.alternative (policy .window opts avoid) doc spec =
      .force (pkg.text "name") (pkg.text "version")
        (match pkg.get "_isSemVerMajor" with | .bool b => some b | _ => none) := by
  have h := (resolution .force doc spec avoid opts pkg).mp ⟨edit,ok⟩
  simp [Remedy.alternative,Id.run,policy] at h ⊢
  simp [h,pure]
  cases pkg.get "_isSemVerMajor" <;> rfl

def observations (pkg : Option Json) : String → Bool
  | "missing" => pkg.isNone
  | _ => Pick.marked pkg

theorem cli_blocked (doc : Json) (spec avoid : String) (opts : Pick.Options) (pkg edit : Json)
    (cutoff : Int) (active : opts.before = some cutoff)
    (unbounded : issue .unrestricted doc spec avoid opts = .arr [.bool true,edit,pkg]) :
    (Remedy.window (policy .window opts avoid) doc spec).isSome = true ↔
      follow (observations (Pick.pick doc spec (policy .window opts avoid)).toOption)
        (rules.get "blocked") = .bool true := by
  have h := (resolution .unrestricted doc spec avoid opts pkg).mp ⟨edit,unbounded⟩
  rw [wire_blocked]
  simp only [Remedy.window,← lift_window,h,observations]
  have time : (policy .window opts avoid).before = some cutoff := active
  cases h' : (Pick.pick doc spec (policy .window opts avoid)).toOption with
  | none => simp [time,Except.toOption,guard]
  | some limited =>
    cases Pick.marked (some limited) <;> simp [time,Except.toOption,guard]

end Vnpm.Api.ArbReportChoice
