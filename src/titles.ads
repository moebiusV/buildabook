--  titles.ads -- make the titles written in the outline and in the chapter headings agree (`buildabook titles`).

with Build;

package Titles is

   --  Where the two differ, the one that git shows was given its title later is written to the other.  A title that
   --  is missing on one side is copied from the other.  When git cannot say (not tracked, both changed in the same
   --  commit, or both changed and not committed) both are printed and the answer is read from standard input.
   --  Dry_Run writes and asks nothing.  Ok is False when a difference is left.
   procedure Reconcile (Q : Build.Request; Dry_Run : Boolean; Ok : out Boolean);

   --  The lint the build makes first: say every entry whose outline title and heading title are both there and differ.
   --  Ok is False when there is one.  A project that cannot be read passes: the build says what is wrong with it.
   procedure Lint (Q : Build.Request; Ok : out Boolean);

end Titles;
