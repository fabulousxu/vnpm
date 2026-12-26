import Vnpm.Commands.PatchRollback
import Vnpm.Runtime.PatchRebase

namespace Vnpm.PatchCommand

open CLI Config Vnpm.Runtime Lifecycle.Implicit

/-- Exactly a strict rejection, direct or nested under a failed installation
    rollback, can trigger metadata restoration. Messages are irrelevant. -/
theorem refused_iff (r : Reification) (policy : Snapshot) :
    r.refused policy = true ↔ policy.review.isSome = true ∧
      (r.result.errorCode = "ESTRICTALLOWSCRIPTS" ∨
        (r.result.errorCode = "EREIFYROLLBACK" ∧ ∃ cause,
          r.rollbackCause = some cause ∧ cause.errorCode = "ESTRICTALLOWSCRIPTS")) := by
  rcases r with ⟨result, _ | cause⟩ <;> cases h : policy.review <;>
    simp [Reification.refused, Snapshot.reject, Snapshot.restore, h]

theorem failed_rollback (cfg : Layers) (policy : Snapshot) (original : Result) (report : String) :
    let failed := rollbackFailure cfg original report
    failed.result.errorCode = "EREIFYROLLBACK" ∧ failed.rollbackCause = some original ∧
    failed.refused policy = policy.reject original := by
  simp [rollbackFailure, Reification.refused, Snapshot.reject, Snapshot.restore, commandError]

/-- The ordinary failed reify result is returned intact and no inverse runs. -/
theorem pass_through (cfg : Layers) (root : System.FilePath) (policy : Snapshot)
    (writes : List Transaction.Write) (original : Result) (restore : Transaction.Write → IO Unit)
    (other : original.errorCode ≠ "ESTRICTALLOWSCRIPTS") :
    recoverChange cfg root policy writes {result := original} restore = pure original := by
  simp [recoverChange, Reification.refused, Snapshot.reject, Snapshot.restore, other]

theorem restore_errors (cfg : Layers) (original : Result) (failures : List RestoreFailure) :
    let result := restoreResult cfg original failures
    match failures with
    | [] => result = original
    | _ :: _ => result.errorCode = "EPATCHROLLBACK" ∧
        result.errorDetails = ("cause", original.errorCode) ::
          failures.map (fun f => ("restore " ++ f.path, fileCode f.cause)) := by
  cases failures <;> simp [restoreResult, commandError]

private theorem stepBind {α β : Type} (op : IO α) (next : α → IO β) (s : ST.Internal.Void IO.RealWorld) :
    (op >>= next) s = (match op s with | .ok x u => next x u | .error e u => .error e u) := by
  change EST.bind op next s = _
  cases h : op s <;> simp only [EST.bind, h]

private theorem stepPure {α : Type} (x : α) (s : ST.Internal.Void IO.RealWorld) :
    (pure x : IO α) s = .ok x s := rfl

private theorem stepLift {α : Type} (action : IO α) (s : ST.Internal.Void IO.RealWorld) :
    (liftM action.toBaseIO : IO (Except IO.Error α)) s =
      (match action s with | .ok x u => .ok (.ok x) u | .error e u => .ok (.error e) u) := by
  change BaseIO.toEIO (EIO.toBaseIO action) s = _
  cases h : action s <;> simp only [BaseIO.toEIO, EIO.toBaseIO, h]

/-- If the patch inverse fails, the manifest inverse still runs in the
    resulting state. Its failure, if any, follows the first one. -/
theorem continue_on_error (cfg : Layers) (root : System.FilePath) (policy : Snapshot)
    (patch manifest : Transaction.Write) (out : Reification) (restore : Transaction.Write → IO Unit)
    (s t : ST.Internal.Void IO.RealWorld) (err : IO.Error)
    (refused : out.refused policy = true) (failed : restore patch s = .error err t) :
    let first := RestoreFailure.mk (root / patch.rel).toString err
    recoverChange cfg root policy [patch,manifest] out restore s =
      match restore manifest t with
      | .ok _ u => .ok (restoreResult cfg out.result [first]) u
      | .error second u => .ok (restoreResult cfg out.result
          [first, ⟨(root / manifest.rel).toString,second⟩]) u := by
  simp only [recoverChange, refused, ite_true, List.forIn_cons, List.forIn_nil]
  cases h : restore manifest t <;> simp only [stepBind, stepLift, stepPure, failed, h]
  all_goals rfl

end Vnpm.PatchCommand

namespace Vnpm.Runtime.PatchRebase

/-- For every operation and initial state, cleanup sees the post-operation
    state. Neither a success nor an IO error is changed by cleanup. -/
theorem preserve_result {α : Type} (action : IO α) (after : BaseIO Unit)
    (s : ST.Internal.Void IO.RealWorld) :
    (preserve action after).toBaseIO s =
      match action.toBaseIO s with
      | .mk result t => match after t with | .mk _ u => .mk result u := by
  change (EIO.toBaseIO (EST.bind (BaseIO.toEIO action.toBaseIO)
    (fun result => EST.bind (BaseIO.toEIO after) (fun _ => EIO.ofExcept result)))) s = _
  cases h : action s with
  | ok value t =>
    cases k : after t
    simp only [EIO.toBaseIO, EST.bind, BaseIO.toEIO, h, k]
    rfl
  | error err t =>
    cases k : after t
    simp only [EIO.toBaseIO, EST.bind, BaseIO.toEIO, h, k]
    rfl

end Vnpm.Runtime.PatchRebase
