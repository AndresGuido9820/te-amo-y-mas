"""Bridge for the old Waveshare HAT (no PWR). One packed frame on stdin.
The vendor's unmodified epd7in5bc.py supplies init, command and sleep.
"""
import sys, time, types, importlib.util, fcntl
from pathlib import Path

def check(data):
    if len(data) != 640*384//2 or not set(data) <= {a*16+b for a in (0,3,4) for b in (0,3,4)}:
        raise ValueError("Trama V1 inválida")

def send(panel, data, write, read, delay=time.sleep, clock=time.monotonic):
    check(data)
    if (panel.width,panel.height)!=(640,384):
        raise ValueError("Controlador incorrecto")
    def wait(limit=5, require_low=False):
        end=clock()+limit
        low=False
        while clock()<end:
            if not read():
                low=True
            elif low or not require_low:
                return
            elif clock()>end-limit+2:
                raise TimeoutError("BUSY no se activó")
            delay(.025)
        raise TimeoutError("BUSY no se liberó")
    panel.ReadBusy=wait
    if panel.init()!=0:
        raise RuntimeError("No se pudo iniciar el HAT")
    wait()
    panel.send_command(0x10)
    write(data)
    try:
        panel.send_command(0x04)
        delay(.1)
        wait()
        start=clock()
        panel.send_command(0x12)
        wait(38,True)
        elapsed=clock()-start
        if elapsed<1:
            raise RuntimeError("BUSY demasiado corto")
        return elapsed
    finally:
        panel.sleep()

def main():
    data=sys.stdin.buffer.read(122881)
    check(data)
    import lgpio as gpio, spidev
    lib=Path.home()/'e-Paper/RaspberryPi_JetsonNano/python/lib/waveshare_epd/epd7in5bc.py'
    # Supply only the old board's pins. Never import generic epdconfig, which toggles GPIO18.
    cfg=types.ModuleType("marco_v1.epdconfig")
    package=types.ModuleType("marco_v1")
    package.epdconfig=cfg
    sys.modules["marco_v1"]=package
    sys.modules["marco_v1.epdconfig"]=cfg
    cfg.RST_PIN,cfg.DC_PIN,cfg.BUSY_PIN,cfg.CS_PIN=17,25,24,8
    spec=importlib.util.spec_from_file_location("marco_v1.epd7in5bc",lib)
    module=importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    if (module.EPD_WIDTH,module.EPD_HEIGHT)!=(640,384):
        raise RuntimeError("Controlador incorrecto")
    with open('/dev/spidev0.0','rb') as lock:
        fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        chip=gpio.gpiochip_open(0)
        bus=spidev.SpiDev()
        try:
            gpio.gpio_claim_input(chip,24,gpio.SET_PULL_DOWN)
            gpio.gpio_claim_output(chip,17,1)
            gpio.gpio_claim_output(chip,25,1)
            bus.open(0,0)
            bus.max_speed_hz=4000000
            bus.mode=0
            def put(pin,value):
                if pin in (17,25): gpio.gpio_write(chip,pin,value)
            cfg.digital_write=put
            cfg.delay_ms=lambda ms:time.sleep(ms/1000)
            cfg.module_init=lambda:0
            cfg.module_exit=lambda:None
            cfg.spi_writebyte=bus.writebytes
            def write(b):
                put(25,1)
                bus.writebytes2(b)
            elapsed=send(module.EPD(),data,write,lambda:gpio.gpio_read(chip,24))
            print("Ciclo BUSY completado %.2f s"%elapsed)
        finally:
            bus.close()
            gpio.gpiochip_close(chip)

if __name__=="__main__":
    main()
