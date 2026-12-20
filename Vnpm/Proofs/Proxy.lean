import Vnpm.Registry.Proxy

namespace Vnpm.Registry.Proxy

theorem domain_match (host rule : String) :
    matchesHost host rule = true ↔ domain rule ≠ [] ∧
      (domain rule).isPrefixOf (host.splitOn ".").reverse = true := by
  simp [matchesHost]

theorem bypass_direct (s : Settings) (u : Address.URL) (rule : String)
    (mem : rule ∈ s.noProxy) (matched : matchesHost (hostname u) rule = true) :
    select s u = none := by
  have yes : bypass s u = true := List.any_eq_true.mpr ⟨rule, mem, matched⟩
  simp [select, yes]

theorem explicit_wins (s : Settings) (u : Address.URL)
    (present : s.explicit.isEmpty = false) (allow : bypass s u = false) :
    select s u = some s.explicit := by
  simp [select, allow, present]

theorem https_no_fallback (s : Settings) (u : Address.URL)
    (secure : u.scheme = "https") (noOverride : s.explicit = "") (noHttps : s.https = "") :
    select s u = none := by
  simp [select, secure, noOverride, noHttps]

end Vnpm.Registry.Proxy
