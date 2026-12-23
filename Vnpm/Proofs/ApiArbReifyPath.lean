import Vnpm.Api.ArbReifyPath
import Vnpm.Proofs.ApiArbNodeFlags
import Vnpm.Proofs.BinLinks

namespace Vnpm.Api.ArbReifyPath
open ArbDecision

theorem entry_iff (path : String) :
    plan (.arr [.str "entry",.str path]) = .ok .null ↔
      Install.BinLinks.safe path = true ∧ "node_modules" ∈ (path.splitOn "/").dropLast := by
  simp [plan,entry]

theorem components (path part : String) (ok : entry path = true)
    (mem : part ∈ path.splitOn "/") :
    part ≠ ".." ∧ part ≠ "" ∧ part.toLower ≠ ".git" := by
  simp only [entry,Bool.and_eq_true] at ok
  exact Install.BinLinks.safe_component path part ok.1 mem

theorem pair_iff (a b : String) :
    plan (.arr [.str "pair",.str a,.str b]) = .ok .null ↔
      entry a = true ∧ entry b = true ∧ inside a b = false ∧ inside b a = false := by
  simp only [plan]
  split <;> simp_all [pair,and_assoc]

theorem distinct (a b : String) (ok : plan (.arr [.str "pair",.str a,.str b]) = .ok .null) :
    a ≠ b := by
  have h := (pair_iff a b).mp ok
  intro e
  simp [inside,e] at h

theorem below (path suffix : String) :
    plan (.arr [.str "pair",.str path,.str (path ++ "/" ++ suffix)]) = .error outside := by
  have h : inside (path ++ "/" ++ suffix) path = true := by
    simp [inside,String.startsWith_string_iff]
  simp [plan,pair,h]

theorem above (path suffix : String) :
    plan (.arr [.str "pair",.str (path ++ "/" ++ suffix),.str path]) = .error outside := by
  have h : inside (path ++ "/" ++ suffix) path = true := by
    simp [inside,String.startsWith_string_iff]
  simp [plan,pair,h]

theorem retry_rule (read : String → Bool) :
    follow read (rules.get "retry") = .str (
      if read "missing" then (if read "retried" then "ignore" else "again")
      else if read "exists" || read "nonempty" then "replace" else "throw") := by
  change follow read (retry.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  change Json.str (retry.run read) = _
  simp [retry,Tree.run,ArbNodeFlags.alternatives_run]

theorem again_iff (read : String → Bool) :
    follow read (rules.get "retry") = .str "again" ↔
      read "missing" = true ∧ read "retried" = false := by
  rw [retry_rule]
  split <;> split <;> simp_all

theorem collision_iff (read : String → Bool) :
    follow read (rules.get "retry") = .str "replace" ↔
      read "missing" = false ∧ (read "exists" = true ∨ read "nonempty" = true) := by
  rw [retry_rule]
  split <;> split <;> simp_all

theorem no_more_retries (read : String → Bool) (second : read "retried" = true)
    (missing : read "missing" = true) :
    follow read (rules.get "retry") = .str "ignore" ∧ retry.trace read = ["missing","retried"] := by
  simp [retry_rule,retry,Tree.trace,missing,second]

theorem creation_rule (read : String → Bool) :
    follow read (rules.get "creation") = .str (
      if read "created" then (if read "first" then "record" else "continue")
      else if read "exists" then (if read "directory" then "continue" else "blocked")
      else "throw") := by
  change follow read (creation.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  rfl

theorem record_iff (read : String → Bool) :
    follow read (rules.get "creation") = .str "record" ↔
      read "created" = true ∧ read "first" = true := by
  rw [creation_rule]
  split <;> split <;> simp_all
  split <;> simp_all

theorem concurrent_iff (read : String → Bool) (other : read "created" = false) :
    follow read (rules.get "creation") = .str "continue" ↔
      read "exists" = true ∧ read "directory" = true := by
  rw [creation_rule]
  simp only [other,Bool.false_eq_true,↓reduceIte]
  split <;> simp_all

theorem create_failure (read : String → Bool)
    (failed : read "created" = false) (other : read "exists" = false) :
    follow read (rules.get "creation") = .str "throw" ∧
    creation.trace read = ["created","exists"] := by
  simp [creation_rule,creation,Tree.trace,failed,other]

theorem occupied (read : String → Bool)
    (failed : read "created" = false) (conflict : read "exists" = true)
    (bad : read "directory" = false) :
    follow read (rules.get "creation") = .str "blocked" ∧
    creation.trace read = ["created","exists","directory"] := by
  simp [creation_rule,creation,Tree.trace,failed,conflict,bad]

end Vnpm.Api.ArbReifyPath
