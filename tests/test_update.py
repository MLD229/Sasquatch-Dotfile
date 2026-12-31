import os, subprocess, tempfile, unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parent.parent
class Update(unittest.TestCase):
    def test_script_guards(self):
        s = (ROOT/"scripts/update.sh").read_text()
        for needle in ["merge --ff-only", "arbre sale", "divergent",
                       "daemon-reload", "doctor.sh", "--dry-run", "--session"]:
            self.assertIn(needle, s)
        self.assertNotIn("systemctl reboot", s)
        self.assertNotRegex(s, r"(?m)^\s*rm -rf")
    def test_dirty_refused_and_dry_run(self):
        with tempfile.TemporaryDirectory() as d:
            d = Path(d); repo = d/"repo"; repo.mkdir()
            subprocess.run(["git","init","-q","-b","main",str(repo)],check=True)
            (repo/"scripts").mkdir()
            for f in ["scripts/update.sh","scripts/doctor.sh","install-lib.sh"]:
                src = ROOT/f; dst = repo/f; dst.parent.mkdir(parents=True,exist_ok=True)
                dst.write_text(src.read_text())
            env = {**os.environ,"HOME":str(d),"GIT_AUTHOR_NAME":"t","GIT_AUTHOR_EMAIL":"t@t",
                   "GIT_COMMITTER_NAME":"t","GIT_COMMITTER_EMAIL":"t@t"}
            subprocess.run(["git","-C",str(repo),"add","-A"],check=True,env=env)
            subprocess.run(["git","-C",str(repo),"commit","-qm","x"],check=True,env=env)
            subprocess.run(["git","clone","-q",str(repo),str(d/"origin.git")],check=True,env=env)
            subprocess.run(["git","-C",str(repo),"remote","add","origin",str(d/"origin.git")],check=True,env=env)
            r = subprocess.run(["bash",str(repo/"scripts/update.sh"),"--dry-run"],
                               capture_output=True,text=True,env=env)
            self.assertEqual(r.returncode,0,r.stdout+r.stderr)
            (repo/"sale.txt").write_text("x")
            r = subprocess.run(["bash",str(repo/"scripts/update.sh")],
                               capture_output=True,text=True,env=env)
            self.assertEqual(r.returncode,1)
            self.assertIn("arbre sale",r.stdout)
if __name__ == "__main__": unittest.main()
