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
    def test_runtime_state_survives_update(self):
        # settings.json/bar.json/hypridle.conf écrits en runtime et un
        # fichier généré sale ne bloquent pas l'update, même si l'amont
        # touche les mêmes fichiers ; l'état utilisateur est restauré,
        # le généré repart de l'amont, une sauvegarde existe.
        with tempfile.TemporaryDirectory() as d:
            d = Path(d); repo = d/"repo"; repo.mkdir()
            env = {**os.environ,"HOME":str(d),"GIT_AUTHOR_NAME":"t","GIT_AUTHOR_EMAIL":"t@t",
                   "GIT_COMMITTER_NAME":"t","GIT_COMMITTER_EMAIL":"t@t"}
            def git(*a, cwd=repo):
                subprocess.run(["git","-C",str(cwd),*a],check=True,env=env,
                               capture_output=True,text=True)
            subprocess.run(["git","init","-q","-b","main",str(repo)],check=True)
            for f in ["scripts/update.sh","scripts/doctor.sh","install-lib.sh"]:
                dst = repo/f; dst.parent.mkdir(parents=True,exist_ok=True)
                dst.write_text((ROOT/f).read_text())
            files = {"settings/settings.json":"{}\n","cc/bar/bar.json":"{}\n",
                     "hypr/hypridle.conf":"base\n","kitty/kitty.conf":"base\n"}
            for f, txt in files.items():
                dst = repo/f; dst.parent.mkdir(parents=True,exist_ok=True)
                dst.write_text(txt)
            git("add","-A"); git("commit","-qm","base")
            subprocess.run(["git","clone","-q","--bare",str(repo),str(d/"origin.git")],
                           check=True,env=env)
            git("remote","add","origin",str(d/"origin.git"))
            # Amont avance sur les mêmes fichiers.
            up = d/"up"
            subprocess.run(["git","clone","-q",str(d/"origin.git"),str(up)],
                           check=True,env=env)
            for f in files: (up/f).write_text("amont\n")
            git("add","-A",cwd=up); git("commit","-qm","amont",cwd=up)
            git("push","-q","origin","main",cwd=up)
            # État runtime local + généré sale + theme.lua non suivi.
            (repo/"settings/settings.json").write_text('{"user":1}\n')
            (repo/"cc/bar/bar.json").write_text('{"pins":1}\n')
            (repo/"hypr/hypridle.conf").write_text("user\n")
            (repo/"kitty/kitty.conf").write_text("palette locale\n")
            (repo/"hypr/theme.lua").write_text("-- généré\n")
            r = subprocess.run(["bash",str(repo/"scripts/update.sh"),"--no-restart"],
                               capture_output=True,text=True,env=env)
            self.assertIn("Update terminé",r.stdout,r.stdout+r.stderr)
            self.assertEqual((repo/"settings/settings.json").read_text(),'{"user":1}\n')
            self.assertEqual((repo/"cc/bar/bar.json").read_text(),'{"pins":1}\n')
            self.assertEqual((repo/"hypr/hypridle.conf").read_text(),"user\n")
            self.assertEqual((repo/"kitty/kitty.conf").read_text(),"amont\n")
            backups = list((d/".local/state/sasquatch").glob("backup-*/kitty/kitty.conf"))
            self.assertEqual(len(backups),1)
            self.assertEqual(backups[0].read_text(),"palette locale\n")
            # Déjà à jour : un généré retouché à la main n'est plus écrasé.
            (repo/"kitty/kitty.conf").write_text("manuel\n")
            r = subprocess.run(["bash",str(repo/"scripts/update.sh"),"--no-restart"],
                               capture_output=True,text=True,env=env)
            self.assertIn("Déjà à jour",r.stdout,r.stdout+r.stderr)
            self.assertEqual((repo/"kitty/kitty.conf").read_text(),"manuel\n")
if __name__ == "__main__": unittest.main()
