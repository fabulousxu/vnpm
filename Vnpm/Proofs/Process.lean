import Vnpm.Runtime.Posix

namespace Vnpm.Lifecycle.Process

theorem exited (code : Nat) (h : code < 256) : decode code = .exited code := by
  simp [decode,h]

theorem signaled (number : Nat) (h : number < 256) :
    decode (256 + number) = .signaled number := by
  have low : ¬256 + number < 256 := by omega
  have high : 256 + number < 512 := by omega
  simp [decode,low,high]

theorem failed (errno : Nat) : decode (512 + errno) = .failed errno := by
  have low : ¬512 + errno < 256 := by omega
  have high : ¬512 + errno < 512 := by omega
  simp [decode,low,high]

theorem signal_ne_exit (number : Nat) (h : number < 128) :
    decode (256 + number) ≠ decode (128 + number) := by
  rw [signaled _ (by omega), exited _ (by omega)]
  intro e
  contradiction

theorem direct {tool : String} (h : tool.contains '/' = true) (env : Config.Environment) :
    candidates tool env = [tool] := by simp [candidates,h]

end Vnpm.Lifecycle.Process

namespace Vnpm.Runtime.Posix

theorem inputs_vectors {cwd shell : String} {args : List String} {env : Config.Environment}
    {paths argv vars : Array String} (ok : inputs cwd shell args env = some (paths, argv, vars)) :
    paths.toList = Lifecycle.Process.candidates shell env ∧ argv.toList = shell :: args ∧
      vars.toList = env.map (fun (k,v) => k ++ "=" ++ v) := by
  simp [inputs] at ok
  grind

theorem inputs_complete {cwd shell : String} {args : List String} {env : Config.Environment}
    {paths argv vars : Array String} (ok : inputs cwd shell args env = some (paths, argv, vars)) :
    (∀ s ∈ cwd :: (paths.toList ++ argv.toList ++ vars.toList), s.contains '\x00' = false) ∧
    (∀ pair ∈ env, pair.1.isEmpty = false ∧ pair.1.contains '=' = false ∧
      pair.1.contains '\x00' = false ∧ pair.2.contains '\x00' = false) := by
  obtain ⟨a, b, c⟩ := inputs_vectors ok
  rw [a,b,c]
  simp only [inputs] at ok
  split at ok
  · contradiction
  · rename_i safe
    simp [Bool.or_eq_true, List.any_eq_true] at safe
    obtain ⟨⟨⟨⟨dir, tool, arguments⟩, pairs⟩, exec⟩, _⟩ := safe
    simp
    refine ⟨⟨dir, ?_⟩, ?_⟩
    · intro s h
      rcases h with h | rfl | h | ⟨k, v, mem, rfl⟩
      · exact exec _ h
      · exact tool
      · exact arguments s h
      · obtain ⟨⟨_, key⟩, value⟩ := pairs k v mem
        simp [key, value]
    · intro k v h
      obtain ⟨⟨⟨valid, sep⟩, key⟩, value⟩ := pairs k v h
      exact ⟨valid, sep, key, value⟩

theorem signal_exact (n : Nat) (code : UInt32) :
    signal? n = some code ↔ 0 < n ∧ n < 128 ∧ code.toNat = n := by
  unfold signal?
  split <;> simp_all
  · rw [← UInt32.toNat_inj, UInt32.toNat_ofNat', Nat.mod_eq_of_lt (by omega)]
    exact eq_comm
  · omega

end Vnpm.Runtime.Posix
