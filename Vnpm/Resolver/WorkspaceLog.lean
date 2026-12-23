namespace Vnpm.Resolver.WorkspaceLog

def category := "workspaces"
def empty := "filter set, but no workspaces present"
def absent (name : String) := name ++ " in filter set, but not in workspaces"
def missing (name : String) := name ++ " in filter set, but no workspace folder present"

end Vnpm.Resolver.WorkspaceLog
