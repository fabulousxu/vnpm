import Vnpm.Api.ArbReview
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbReview
open ArbDecision Lifecycle Graph

theorem stop_if (read : String → Bool) :
    follow read (rules.get "stop") =
      .bool ((read "ignored" && read "omit") || read "bypass" || read "missing") := by
  change follow read (stop.encode id Json.bool) = _
  simp [stop,ArbNodeFlags.wire_any,Bool.or_assoc]

theorem exclude_if (read : String → Bool) :
    follow read (rules.get "exclude") =
      .bool (read "root" || read "workspace" || read "link" || read "bundled" ||
        read "inert" || (read "skip" && read "extraneous" && read "parentless" && read "unlinked")) := by
  change follow read (exclude.encode id Json.bool) = _
  simp [exclude,ArbNodeFlags.wire_any,Bool.or_assoc,Bool.and_assoc]

theorem ignored_short (read : String → Bool) (ignored : read "ignored")
    (ho : read "omit") : stop.trace read = ["ignored","omit"] := by
  simp [stop,anyOf,alternatives,requireAll,ArbDecision.Tree.trace,ignored,ho]

theorem root_short (read : String → Bool) (h : read "root") :
    exclude.trace read = ["root"] := by
  simp [exclude,anyOf,alternatives,requireAll,ArbDecision.Tree.trace,h]

theorem attached_short (read : String → Bool) (h : read "parentless" = false) :
    "unlinked" ∉ exclude.trace read := by
  simp [exclude,anyOf,alternatives,requireAll,ArbDecision.Tree.trace,h]

def fields (o : Review.Options) (t : Graph.Tree) (n : Node) (s : ScriptIdentity.Subject) : String → Bool
  | "ignored" => o.ignore
  | "omit" => !o.includeIgnored
  | "bypass" => o.bypass
  | "root" => n.isRoot
  | "workspace" => n.workspace
  | "link" => n.isLink
  | "bundled" => s.bundled
  | "inert" => o.inert.contains n.location
  | "skip" => o.skipExtraneous
  | "extraneous" => (t.flagsAt n.location).extraneous
  | "parentless" => n.parent.isNone
  | "unlinked" => s.links.isEmpty
  | _ => false

theorem enabled (o : Review.Options) (t : Graph.Tree) (n : Node) (s : ScriptIdentity.Subject) :
    follow (fields o t n s) (rules.get "stop") = .bool (!Review.enabled o) := by
  rw [stop_if]
  simp [fields,Review.enabled,Bool.or_comm,Bool.and_comm]

theorem candidate (o : Review.Options) (t : Graph.Tree) (n : Node) (s : ScriptIdentity.Subject) :
    follow (fields o t n s) (rules.get "exclude") = .bool (!Review.candidate o t n s) := by
  rw [exclude_if]
  simp [fields,Review.candidate,Review.included]

theorem pending (o : Review.Options) (t : Graph.Tree) (n : Node) (s : ScriptIdentity.Subject) :
    (follow (fields o t n s) (rules.get "stop") = .bool false ∧
      follow (fields o t n s) (rules.get "exclude") = .bool false ∧
      AllowScripts.verdict s o.entries = none) ↔ Review.pending o t n s := by
  rw [enabled,candidate]
  simp [Review.pending,and_assoc]

theorem line_agrees (i : ExecPolicy.Item) (events : Json.Fields) (nonempty : events.isEmpty = false) :
    ExecPolicy.row i events = some (line i.name
      (if (i.pkg.text "version").isEmpty then "" else "@" ++ i.pkg.text "version") events) := by
  simp [ExecPolicy.row,line,nonempty]

theorem error_message (lines : List String) (help : String) (nonempty : lines ≠ []) :
    message (toString lines.length) lines help = CLI.BuildLog.strictText lines help := by
  simp [message,CLI.BuildLog.strictText,nonempty]

theorem empty_message (help : String) :
    plan (.arr [.str "0",.arr [],.str help]) = .ok (.str
      ("--strict-allow-scripts: 0 package(s) have install scripts not covered by allowScripts:\n\n" ++ help)) := by
  change Except.ok (ε := Error) (Json.str
    (("--strict-allow-scripts: 0 package(s) have install scripts not covered by allowScripts:\n") ++
      ("\n" ++ help))) = _
  rw [← String.append_assoc]
  rfl

theorem invalid_event (count name suffix help : String) :
    plan (.arr [.str count,.arr [.arr [.str name,.str suffix,.arr [.null]]],.str help]) =
      .error invalid := by rfl

end Vnpm.Api.ArbReview
