import Vnpm.Arborist.Plan

namespace Vnpm.Arborist.Plan

theorem dry (ctx : Config.Context) (o : Options) :
    (loaded ctx o).config.flag "dry-run" = o.flag "dryRun" := by
  change (some (Config.Value.flag (o.flag "dryRun")) == some (.flag true)) = _
  cases o.flag "dryRun" <;> rfl

theorem lock_only (ctx : Config.Context) (o : Options) :
    (loaded ctx o).config.flag "package-lock-only" = o.flag "packageLockOnly" := by
  change (some (Config.Value.flag (o.flag "packageLockOnly")) == some (.flag true)) = _
  cases o.flag "packageLockOnly" <;> rfl

theorem skip_scripts (ctx : Config.Context) (o : Options) :
    (loaded ctx o).config.flag "ignore-scripts" = o.flag "ignoreScripts" := by
  change (some (Config.Value.flag (o.flag "ignoreScripts")) == some (.flag true)) = _
  cases o.flag "ignoreScripts" <;> rfl

/-- Standalone Arborist has no earlier npm Config.flatten pass. -/
theorem package_scripts (ctx : Config.Context) (o : Options) :
    (loaded ctx o).config.ignorePackageScripts = o.flag "ignoreScripts" := by
  have noCache : (loaded ctx o).config.flatIgnoreScripts = false := rfl
  simp [Config.Layers.ignorePackageScripts,noCache,skip_scripts]

theorem offline (ctx : Config.Context) (o : Options) :
    (loaded ctx o).config.flag "offline" = o.flag "offline" := by
  change (some (Config.Value.flag (o.flag "offline")) == some (.flag true)) = _
  cases o.flag "offline" <;> rfl

theorem explicit_bypass (ctx : Config.Context) (o : Options) :
    (loaded ctx o).config.flag "dangerously-allow-all-scripts" = true ↔
      o.arb.get "dangerouslyAllowAllScripts" = .bool true := by
  change (some (Config.Value.flag (grant (o.arb.get "dangerouslyAllowAllScripts"))) ==
    some (.flag true)) = true ↔ _
  cases o.arb.get "dangerouslyAllowAllScripts" <;> simp [grant]

end Vnpm.Arborist.Plan
