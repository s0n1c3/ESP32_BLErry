import math

###############################
# Ring-Pulse Animation        #
# Jeder Pedalschlag loest     #
# einen neuen Ring-Pulse aus  #
###############################

#@ solidify:PULSE_RINGS
class PULSE_RINGS
    var strip, matrix, bpp
    var pulses  # Liste aktiver Pulse: jeder Eintrag = aktueller Schritt (0..8)

    def init()
        self.strip = Leds(8 * 8, gpio.pin(gpio.WS2812, 14))
        self.bpp = self.strip.pixel_size()
        var buf = self.strip.pixels_buffer()
        self.matrix = pixmat(buf, 8, 8, self.bpp, true)
        self.pulses = []
        tasmota.add_driver(self)
    end

    def deinit()
        self.strip.clear()
        tasmota.remove_driver(self)
    end

    # Wird vom CSC_READER bei jeder Kurbelumdrehung aufgerufen
    def trigger_pulse()
        self.pulses.push(0)
    end

    def every_50ms()
        self.draw()

        # Alle aktiven Pulse vorwaerts schieben; abgelaufene entfernen
        var i = 0
        while i < size(self.pulses)
            self.pulses[i] = self.pulses[i] + 1
            if self.pulses[i] > 8
                self.pulses.remove(i)
            else
                i += 1
            end
        end
    end

    def draw()
        self.matrix.clear(0x000000)
        var bri = light.get(0, 'bri')
        var cx = 3.5
        var cy = 3.5

        for pulse : self.pulses
            var radius = pulse + 1.0
            for y : 0..7
                for x : 0..7
                    var dx = x - cx
                    var dy = y - cy
                    var dist = math.sqrt(dx*dx + dy*dy)
                    if math.abs(dist - radius) < 0.6
                        var fade = int(255 - (radius * 30))
                        if fade < 0  fade = 0  end
                        var col = (fade << 16) | (fade << 8) | fade
                        self.matrix.set(x, y, col, bri)
                    end
                end
            end
        end

        self.strip.show()
    end
end

###############################
# BLE CSC Reader              #
# Verbindet sich mit dem      #
# Trittfrequenz-Sensor und    #
# zaehlt Kurbelumdrehungen    #
###############################

class CSC_READER : Driver
    var buf
    var anim
    var last_crank_rev
    var connected, connecting

    static var MAC = "987BF37BF936"

    def init(MAC, anim)
        import BLE
        self.anim = anim
        self.connected = false
        self.connecting = false
        self.last_crank_rev = -1

        self.buf = bytes(-16) # buf[0] = Laenge, buf[1..] = Nutzdaten (CSC max 11 Byte)
        self.buf[0] = 15      # Laenge: Flags+WheelRev(6)+CrankRev(4)

        var cbp = tasmota.gen_cb(/e,o,u,h->self.cb(e,o,u,h))
        BLE.conn_cb(cbp, self.buf)
        BLE.set_MAC(bytes(MAC), 0)  # addrType: 0 (public)
        self.subscribe()
    end

    def subscribe()
        import BLE
        tasmota.log("CSC: Subscribe CSC Measurement", 2)
        self.connected = false
        self.connecting = true
        BLE.set_svc("1816")
        BLE.set_chr("2A5B")
        BLE.run(3)
    end

    def every_second()
        if !self.connected && !self.connecting
            self.subscribe()
        end
    end

    def cb(error, op, uuid, handle)
        if op == 5
            tasmota.log("CSC: Verbindung verloren", 2)
            self.connected = false
            self.connecting = false
            self.last_crank_rev = -1
            return
        end
        if op == 4  # CCCD-Write, manche Sensoren liefern hier error!=0
            return
        end
        if error != 0
            tasmota.log("CSC: Fehler " + str(error) + " bei op:" + str(op), 2)
            self.connected = false
            self.connecting = false
            return
        end
        if op == 3
            tasmota.log("CSC: Verbunden, warte auf Notifications", 2)
            self.connected = true
            self.connecting = false
        elif op == 103
            self.parse_csc()
        end
    end

    def parse_csc()
        var len = self.buf[0]
        if len < 1  return end

        var flags  = self.buf[1]
        var offset = 2

        if flags & 0x01
            offset += 6
        end

        if (flags & 0x02) && (len >= offset)
            var crank_rev = self.buf.get(offset, 2)

            if self.last_crank_rev >= 0
                var diff = (crank_rev - self.last_crank_rev) & 0xFFFF
                if diff > 0 && diff <= 5
                    var i = 0
                    while i < diff
                        self.anim.trigger_pulse()
                        i += 1
                    end
                end
            end
            self.last_crank_rev = crank_rev
        end
    end
end

###############################
# Start                       #
###############################

var anim = PULSE_RINGS()
var csc = CSC_READER("987BF37BF936", anim)
tasmota.add_driver(csc)