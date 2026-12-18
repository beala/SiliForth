import sys
from pathlib import Path
from unittest.mock import patch
import unittest, tempfile, os
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'linux'))
import guard


class GuardTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.paths = [Path(tmp.name)/name for name in ('temp','rpm')]
        for p,value in zip(self.paths,['45000','12000']):
            p.write_text(value)

    def test_long_session(self):
        clock = 0
        def tick(_):
            nonlocal clock
            clock += 1
        with patch('guard.time.sleep',tick), patch('guard.time.monotonic',lambda:clock):
            result=guard.supervise(os.getpid(),lambda:clock<1801,self.paths,False)
        self.assertEqual(clock,1801)
        self.assertIsNone(result)

    def test_cooling(self):
        self.assertIsNone(guard.check(79999,12500,0))
        self.assertIn('CPU',guard.check(80000,12500,0))
        self.assertIsNone(guard.check(47000,0,2))
        self.assertIn('stalled',guard.check(47000,0,3))
        self.assertIn('unavailable',guard.check(0,None,3))

    def test_hung_process(self):
        # A real idle child makes no reads. Accelerate watchdog time only.
        import subprocess
        spawn = subprocess.Popen
        children = []
        def stuck(*args):
            child = spawn(['sleep', '60'])
            children.append(child)
            return child
        with patch('guard.sensors',return_value=self.paths), patch('guard.subprocess.Popen',side_effect=stuck), patch('guard.time.monotonic',side_effect=range(0,100000,20)), patch('guard.time.sleep'):
            self.assertEqual(guard.run('console'),1)
        self.assertIsNotNone(children[0].poll())

    def test_stopped_reads(self):
        with patch('guard.time.sleep'),patch('guard.time.monotonic',side_effect=[0,1,14]),patch.object(Path,'read_text',side_effect=['47000','12500','rchar: 50']*2):
            reason=guard.supervise(1,lambda:True,self.paths,False)
        self.assertIn('stopped reading',reason)

if __name__=='__main__':
    unittest.main()
