import Vnpm.Exec.Command

namespace Vnpm.Exec

theorem selected_bin {pkg : Json} {name : String} (selected : bin pkg = some name) :
    ∃ body, (name,body) ∈ (pkg.get "bin").fields := by
  unfold bin selectBin at selected
  cases h : (pkg.get "bin").fields with
  | nil => simp [h] at selected
  | cons entry rest =>
    obtain ⟨key,body⟩ := entry
    simp only [h,bind,Option.bind] at selected
    split at selected
    · simp_all
    · split at selected
      · rename_i found
        cases selected
        obtain ⟨⟨n,b⟩,member,valid⟩ := List.any_eq_true.mp found
        simp only [Bool.and_eq_true, beq_iff_eq] at valid
        exact ⟨b, valid.1 ▸ member⟩
      · contradiction

theorem preserves_tail {args next : List String} {pkg : Json} (ok : substitute args pkg = .ok next) :
    next.tail = args.tail ∧ (∃ name body, next.head? = some name ∧ (name,body) ∈ (pkg.get "bin").fields) := by
  unfold substitute at ok
  split at ok
  · rename_i name choice
    obtain ⟨body,member⟩ := selected_bin choice
    cases ok
    exact ⟨rfl, name, body, rfl, member⟩
  · contradiction

/-- Read exactly one single-quoted POSIX word. In the quoted state
    every character is literal except a single quote, which either
    closes the word or starts the close-escape-reopen sequence. -/
def readBody : List Char → Option (List Char)
  | [] => none
  | c :: rest =>
    if c == '\'' then
      if rest.isEmpty then some []
      else if rest.take 3 == ['\\','\'','\''] then (readBody (rest.drop 3)).map ('\'' :: ·)
      else none
    else (readBody rest).map (c :: ·)
termination_by xs => xs.length
decreasing_by all_goals simp <;> omega

def readLiteral (s : String) : Option String := do
  let '\'' :: rest := s.toList | none
  return String.ofList (← readBody rest)

theorem encoded_body (cs : List Char) :
    readBody (cs.flatMap encoded ++ ['\'']) = some cs := by
  induction cs with
  | nil => simp [readBody]
  | cons c tail ih =>
    rw [List.flatMap_cons,List.append_assoc]
    by_cases quote : c = '\''
    · subst c
      change readBody ('\'' :: '\\' :: '\'' :: '\'' :: _) = _
      rw [readBody]
      simp [ih]
    · simp [encoded,quote]
      rw [readBody]
      simp [quote,ih]

theorem literal_roundtrip (name : String) : readLiteral (literal name) = some name := by
  simp [literal,readLiteral,encoded_body]

theorem posix_command {shell : String} (posix : shellBase shell ∉ ["cmd","powershell","pwsh"])
    (name : String) (args : List String) :
    invocation shell "" (name :: args) = .ok ⟨literal name,args⟩ := by
  simp [invocation]
  split <;> simp_all <;> rfl

theorem require_top {spec : Package.Spec.Result} {cache : Bool} {n : Graph.Node}
    (hit : matchesRequest spec cache true n) : n.isTop = true := by
  simp [matchesRequest,byName,view] at hit
  exact hit.1.1.2

theorem cache_exact {spec : Package.Spec.Result} {shallow : Bool} {n : Graph.Node}
    (hit : matchesRequest spec true shallow n) (versioned : spec.request.rawSpec ≠ "*") :
    spec.type = "version" ∧ n.pkgid = spec.request.raw := by
  simp [matchesRequest,byName,view,versioned] at hit
  exact hit.2

theorem directory_not_local {spec : Package.Spec.Result} (dir : spec.type = "directory")
    (pkg : Json) (n : Graph.Node) : matchesManifest spec false pkg n = false := by
  simp [matchesManifest,bySource,dir]

end Vnpm.Exec
