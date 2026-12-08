from pathlib import Path
from tempfile import TemporaryDirectory
import os
import subprocess
import unittest


class DhcpHookTest(unittest.TestCase):
    def test_dynamic_lease_renew_and_release(self):
        hook = Path(__file__).with_name("dhcp-hook.sh")
        with TemporaryDirectory(prefix="agentos-dhcp-test-") as directory:
            root = Path(directory)
            fake_ip, fake_busybox = root / "ip", root / "busybox"
            fake_ip.write_text(
                '#!/bin/sh\nprintf "%s\\n" "$*" >> "$MOCK_IP_LOG"\n'
                'if [ "$1" = "-o" ]; then printf "%s\\n" '
                '"2: eth0 inet 10.0.2.15/24 scope global eth0"; fi\n'
            )
            fake_busybox.write_text('#!/bin/sh\nexec "$@"\n')
            for command in (fake_ip, fake_busybox):
                command.chmod(0o755)
            logfile, resolver = root / "ip.log", root / "resolv.conf"
            lease = {
                **os.environ,
                "AGENTOS_RUN_DIR": directory,
                "AGENTOS_IP_TOOL": str(fake_ip),
                "AGENTOS_BUSYBOX": str(fake_busybox),
                "AGENTOS_RESOLV_CONF": str(resolver),
                "MOCK_IP_LOG": str(logfile),
                "interface": "eth0",
                "ip": "192.168.92.41",
                "subnet": "255.255.254.0",
                "router": "192.168.93.1",
                "dns": "192.168.93.1 1.1.1.1",
            }
            bound = subprocess.run([hook, "bound"], env=lease, capture_output=True, text=True, check=True)
            self.assertEqual(bound.stdout, "AGENT_OS_GUEST_IPV4=192.168.92.41\n")
            self.assertEqual((root / "dhcp-ready").read_text(), "192.168.92.41/23 192.168.93.1\n")
            self.assertEqual(resolver.read_text(), "nameserver 192.168.93.1\nnameserver 1.1.1.1\n")
            self.assertIn("address del 10.0.2.15/24", logfile.read_text())
            renewed = subprocess.run([hook, "renew"], env=lease, capture_output=True, text=True, check=True)
            self.assertEqual(renewed.stdout, "")
            wrong_gateway = {**lease, "router": "192.168.99.1"}
            self.assertNotEqual(subprocess.run([hook, "renew"], env=wrong_gateway).returncode, 0)
            subprocess.run([hook, "deconfig"], env=lease, check=True)
            self.assertFalse((root / "dhcp-ready").exists())
            self.assertIn("route del default via 192.168.93.1", logfile.read_text())


if __name__ == "__main__":
    unittest.main()
