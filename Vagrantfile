# -*- mode: ruby -*-
# vi: set ft=ruby :
#
# VM Linux du lab : vm-lan, vm-dmz, kali.
# pfSense n'est PAS géré ici (pas de box officielle) : voir infra/pfsense/README.md.
# Ordre impératif : pfSense démarrée AVANT `vagrant up` (les VM sortent par elle).
#
# Particularité Vagrant : la 1re carte réseau est toujours une NAT VirtualBox (pour `vagrant ssh`).
# Elle contournerait pfSense : base.sh lui retire route par défaut et DNS et la verrouille (SDR-004).

LAB = File.readlines(File.join(__dir__, "lab.conf")).each_with_object({}) do |line, h|
  line = line.strip
  next if line.empty? || line.start_with?("#")
  key, value = line.split("=", 2)
  h[key] = value.to_s.delete('"')
end

ADMIN_PUBKEY = File.join(__dir__, ".secrets", "admin_ed25519.pub")
if %w[up provision reload].include?(ARGV[0]) && !File.exist?(ADMIN_PUBKEY)
  abort "Secrets absents : lancer d'abord ./scripts/init-secrets.sh"
end

# Épingler box_version après le premier `vagrant up` (voir `vagrant box list`) : docs/reproductibilite.md
DEBIAN_BOX = "debian/bookworm64"
KALI_BOX   = "kalilinux/rolling"

Vagrant.configure("2") do |config|
  config.vm.box_check_update = false
  config.vm.synced_folder ".", "/vagrant", disabled: true

  config.vm.provider "virtualbox" do |vb|
    vb.linked_clone = true
    vb.check_guest_additions = false
  end

  # ---------------------------------------------------------------- LAN
  config.vm.define "vm-lan" do |m|
    m.vm.box = DEBIAN_BOX
    m.vm.hostname = "vm-lan"
    m.vm.network "private_network", ip: LAB["VM_LAN_IP"], netmask: "255.255.255.0"
    # Seule la configuration de la zone LAN est copiée sur la VM (moindre connaissance)
    m.vm.synced_folder "services/lan", "/opt/lab/lan", type: "rsync",
      rsync__exclude: [".env", "secrets/"], rsync__args: ["--archive", "--delete", "--compress"]
    m.vm.provider "virtualbox" do |vb|
      vb.name = "lab-vm-lan"
      vb.memory = 2048
      vb.cpus = 2
    end
    m.vm.provision "file", source: "infra/provision/egress/vm-lan.allow", destination: "/tmp/lab-egress.allow"
    m.vm.provision "base", type: "shell", path: "infra/provision/base.sh",
      env: { "LAB_GW" => LAB["PF_LAN_IP"], "LAB_IF_ADDR" => LAB["VM_LAN_IP"],
             "SSH_ALLOW" => "vagrant@10.0.2.2" }
    m.vm.provision "docker", type: "shell", path: "infra/provision/docker.sh"
    m.vm.provision "egress", type: "shell", path: "infra/provision/docker-egress.sh"
  end

  # ---------------------------------------------------------------- DMZ
  config.vm.define "vm-dmz" do |m|
    m.vm.box = DEBIAN_BOX
    m.vm.hostname = "vm-dmz"
    m.vm.network "private_network", ip: LAB["VM_DMZ_IP"], netmask: "255.255.255.0",
      virtualbox__intnet: LAB["DMZ_INTNET"]
    m.vm.synced_folder "services/dmz", "/opt/lab/dmz", type: "rsync",
      rsync__exclude: [".env", "nginx/tls/"], rsync__args: ["--archive", "--delete", "--compress"]
    m.vm.provider "virtualbox" do |vb|
      vb.name = "lab-vm-dmz"
      vb.memory = 1024
      vb.cpus = 1
    end
    m.vm.provision "file", source: ADMIN_PUBKEY, destination: "/tmp/admin.pub"
    m.vm.provision "file", source: "infra/provision/egress/vm-dmz.allow", destination: "/tmp/lab-egress.allow"
    # Administration de vm-dmz : uniquement par le bastion (vm-lan), avec la clé admin
    m.vm.provision "base", type: "shell", path: "infra/provision/base.sh",
      env: { "LAB_GW" => LAB["PF_DMZ_IP"], "LAB_IF_ADDR" => LAB["VM_DMZ_IP"],
             "SSH_ALLOW" => "vagrant@10.0.2.2 admin@#{LAB['VM_LAN_IP']}",
             "ADMIN_PUBKEY_FILE" => "/tmp/admin.pub" }
    m.vm.provision "docker", type: "shell", path: "infra/provision/docker.sh"
    m.vm.provision "egress", type: "shell", path: "infra/provision/docker-egress.sh"
  end

  # ---------------------------------------------------------------- WAN (attaquant)
  config.vm.define "kali" do |m|
    m.vm.box = KALI_BOX
    m.vm.hostname = "kali"
    m.vm.provider "virtualbox" do |vb|
      vb.name = "lab-kali"
      vb.memory = 2048
      vb.cpus = 2
      vb.gui = false
      # NIC 2 dans le « WAN » (NAT Network) : Vagrant ne sait pas la déclarer nativement
      vb.customize ["modifyvm", :id, "--nic2", "natnetwork", "--nat-network2", LAB["WAN_NATNET"]]
    end
    m.vm.provision "kali", type: "shell", path: "infra/provision/kali.sh",
      env: { "KALI_IP" => LAB["KALI_IP"], "WAN_GW" => LAB["WAN_GW"], "PF_WAN_IP" => LAB["PF_WAN_IP"],
             "LAN_NET" => LAB["LAN_NET"], "DMZ_NET" => LAB["DMZ_NET"] }
  end
end
