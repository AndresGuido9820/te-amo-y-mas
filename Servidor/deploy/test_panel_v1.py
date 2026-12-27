import unittest, panel_v1 as v
class TestPanel(unittest.TestCase):
    width,height=640,384
    def init(self):return 0
    def sleep(self):self.slept=True
    def delay(self,s):self.t+=s
    def send_command(self,cmd):self.commands.append(cmd)
    def invoke(self,read,b=b'\x34'*122880):
        self.t=0;self.commands=[];self.slept=False
        return v.send(self,b,lambda buf:self.assertEqual(buf,b),read,self.delay,lambda:self.t)
    def test_one(self):
        self.assertTrue(13<self.invoke(lambda:not .11<self.t<14.1)<15)
        self.assertEqual(self.commands,[16,4,18]);self.assertTrue(self.slept)
    def test_no_ack(self):
        for stuck in [lambda:True,lambda:self.t<.1]:
            with self.assertRaises(TimeoutError):self.invoke(stuck)
            self.assertLessEqual(self.commands.count(0x12),1)
            self.assertTrue(self.slept)
    def test_invalid(self):
        for frame in [b'',b'\x31'*122880]:
            with self.assertRaises(ValueError):self.invoke(lambda:True,frame)
            self.assertEqual(self.commands,[])
if __name__=='__main__':unittest.main()
