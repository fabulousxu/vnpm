namespace Vnpm.Config.Path

/-- Normalize one component of a rooted path, with the nearest
    component at the head. The drive or share root is not on this stack. -/
def push (stack : List String) (part : String) : List String :=
  if part == "" || part == "." then stack
  else if part == ".." then stack.tail
  else part :: stack

end Vnpm.Config.Path
