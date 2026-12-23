namespace Vnpm.Audit.Repair.Message

/-- Repeated property reads can differ on library objects with getters.
    CLI evidence has a single stable identity for each of these fields. -/
def age (display package version cutoff kept allow : String) :=
  s!"A fix for {display} is available ({package}@{version}) but was published after the configured release-age " ++
    s!"cutoff ({cutoff}), so {kept} was left at a vulnerable version.\n" ++
    s!"To install it, add \"{allow}\" to min-release-age-exclude, or relax min-release-age or before."

def bundled (location owner version parent hint : String) :=
  s!"{location}\nis a bundled dependency of\n{owner}@{version} at {parent}\n" ++
    "It cannot be fixed automatically.\n" ++ s!"Check for updates to the {hint} package."

def manual (loc name range path : String) :=
  s!"Manual fix required in linked project at ./{loc} for {name}@{range}.\n" ++
    s!"'cd ./{path}' and run 'npm audit' for details."

def unavailable (name range : String) := "No fix available for " ++ name ++ "@" ++ range

def update (name version : String) (major : Bool) :=
  s!"Updating {name} to {version}, which is " ++
    if major then "a SemVer major change." else "outside your stated dependency range."

end Vnpm.Audit.Repair.Message
