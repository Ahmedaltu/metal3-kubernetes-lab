# metal3-kubernetes-lab

A fully operational Metal3 development environment running on GCP, provisioning a Kubernetes cluster onto virtual bare metal nodes using the same developer workflow used by Ericsson and Red Hat contributors.

**Metal3** ("metal cubed") is a [CNCF incubating project](https://metal3.io) co-led by Ericsson and Red Hat that brings Kubernetes-native lifecycle management to physical bare metal servers — the same infrastructure powering 5G networks worldwide.

---

## What this demonstrates

- Deploying the full Metal3 stack: Baremetal Operator, Cluster API provider (CAPM3), Ironic, and IPAM on a Kind cluster
- Automatic hardware discovery (CPU, RAM, NICs) of bare metal hosts via Ironic inspection
- Provisioning a Kubernetes target cluster onto bare metal nodes using Cluster API
- Working with BareMetalHost CRDs, Redfish BMC simulation, and iPXE network boot
- The exact developer workflow used in Metal3's CI pipeline

---

## Architecture

```
┌─────────────────────────────────────────────────────────────┐
│                    GCP VM (n2-standard-8)                   │
│                                                             │
│  ┌──────────────────────────────────────────────────────┐  │
│  │              Kind Cluster (Docker)                   │  │
│  │                                                      │  │
│  │  Baremetal Operator  │  CAPM3  │  CAPI  │  IPAM    │  │
│  │  cert-manager        │  Ironic (Docker containers)  │  │
│  └──────────────────────────────────────────────────────┘  │
│                          │                                  │
│                    Redfish API (HTTPS)                      │
│                          │                                  │
│  ┌────────────────────────────────────────────────────────┐ │
│  │            libvirt / KVM (nested virtualization)       │ │
│  │   node-0 (VM)  ←→  virtual BMC    192.168.111.20      │ │
│  │   node-1 (VM)  ←→  virtual BMC    192.168.111.21      │ │
│  └────────────────────────────────────────────────────────┘ │
└─────────────────────────────────────────────────────────────┘
```

### Stack components

| Component | Role |
|---|---|
| **Kind** | Kubernetes IN Docker — the management cluster |
| **Baremetal Operator (BMO)** | Watches BareMetalHost CRDs, drives Ironic provisioning |
| **Ironic** | Talks to BMC controllers, handles PXE boot and OS deployment |
| **CAPM3** | Metal3 infrastructure provider for Cluster API |
| **CAPI** | Generic Kubernetes cluster lifecycle management |
| **IPAM** | IP address management for Metal3 nodes |
| **libvirt/KVM** | Creates virtual bare metal nodes with virtual Redfish BMC |

---

## Prerequisites

- GCP account with $300 free trial credits
- VM: `n2-standard-8` (8 vCPU, 32GB RAM), Ubuntu 22.04 LTS, 100GB disk
- Nested virtualization enabled (`--enable-nested-virtualization`)
- Non-root user with passwordless sudo

---

## Quickstart

### 1. Create the GCP VM

```bash
gcloud compute instances create metal3-lab \
  --zone=us-central1-a \
  --machine-type=n2-standard-8 \
  --image-family=ubuntu-2204-lts \
  --image-project=ubuntu-os-cloud \
  --boot-disk-size=100GB \
  --min-cpu-platform="Intel Cascade Lake" \
  --enable-nested-virtualization
```

### 2. SSH in and set up passwordless sudo

```bash
gcloud compute ssh metal3-lab --zone=us-central1-a

# On the VM — verify you are NOT root
whoami

# Grant passwordless sudo (required by metal3-dev-env scripts)
echo "$(whoami) ALL=(ALL) NOPASSWD: ALL" | sudo tee /etc/sudoers.d/metal3user
```

### 3. Clone and configure

```bash
sudo apt-get install -y make
git clone https://github.com/metal3-io/metal3-dev-env.git
cd metal3-dev-env

cp config_example.sh config_$(whoami).sh
```

Edit `config_$(whoami).sh`:

```bash
export NODES_PLATFORM="fake"    # simulate bare metal with virtual nodes
export IMAGE_OS="Ubuntu"
export CONTAINER_RUNTIME="docker"
export BOOTSTRAP_CLUSTER="kind"
export CONTROL_PLANE_MACHINE_COUNT=1
```

### 4. Deploy the full stack

```bash
make
```

This runs four scripts in sequence — takes 30-60 minutes:

- `01_prepare_host.sh` — installs Docker, libvirt, KVM, kubectl, kind, Go, Ironic deps via Ansible
- `02_configure_host.sh` — creates libvirt network, virtual bare metal VMs with Redfish BMC, downloads OS images
- `03_launch_mgmt_cluster.sh` — creates Kind cluster, deploys all Metal3 operators and controllers
- `04_verify.sh` — verifies all deployments are healthy and BareMetalHosts are in Ready state

### 5. Verify the deployment

```bash
# All pods running
kubectl get pods -A

# Bare metal hosts discovered and available
kubectl get baremetalhosts -n metal3

# Inspect hardware profile of a host
kubectl get baremetalhost node-0 -n metal3 -o yaml
```

---

## Provisioning a target cluster

Once the management cluster is running and bare metal hosts are `available`, provision a full Kubernetes cluster:

```bash
# Create the cluster object
./tests/scripts/provision/cluster.sh

# Provision the control plane onto node-0
./tests/scripts/provision/controlplane.sh

# Provision the worker onto node-1
./tests/scripts/provision/worker.sh

# Watch provisioning progress
watch kubectl get baremetalhosts -n metal3
```

Node states transition: `available → provisioning → provisioned`

---

## Results

After a successful deployment:

```
$ kubectl get baremetalhosts -n metal3
NAME     STATE         CONSUMER      ONLINE   ERROR   AGE
node-0   provisioned   test1-xxxxx   true             15m
node-1   provisioned   test1-yyyyy   true             12m

$ kubectl get machines -n metal3
NAME           CLUSTER   NODENAME       PROVIDERID                              PHASE
test1-xxxxx    test1     test1-xxxxx    metal3://...                            Running
test1-yyyyy    test1     test1-yyyyy    metal3://...                            Running
```

---

## Key concepts

**BareMetalHost CRD** — the core Metal3 resource. Describes a physical server: its BMC address (Redfish/IPMI), MAC address, boot mode, and desired state. The Baremetal Operator reconciles the actual hardware state toward the desired state.

**Ironic** — OpenStack's bare metal provisioning service. Metal3 uses it to talk to BMC controllers, power cycle servers, serve PXE boot images, and deploy OS images. In this lab, Ironic talks to a virtual BMC (sushy-tools) that simulates real Redfish-capable hardware.

**Cluster API (CAPI)** — a Kubernetes subproject that manages the lifecycle of Kubernetes clusters as Kubernetes objects. CAPM3 is the Metal3 implementation — it translates CAPI Machine objects into BareMetalHost provisioning operations.

**Nested virtualization** — running KVM inside a GCP VM. Required because Metal3-dev-env creates real VMs (via libvirt) to simulate bare metal hosts. Without nested virtualization, KVM cannot access hardware acceleration inside a cloud VM.

---

## Teardown

```bash
make clean
```

To avoid GCP charges, stop or delete the VM when not in use:

```bash
gcloud compute instances delete metal3-lab --zone=us-central1-a
```

---

## References

- [Metal3 official docs](https://book.metal3.io)
- [metal3-dev-env repository](https://github.com/metal3-io/metal3-dev-env)
- [Ericsson's Metal3 contributions](https://metal3.io/blog)
- [CNCF Metal3 project page](https://www.cncf.io/projects/metal3/)
- [Cluster API documentation](https://cluster-api.sigs.k8s.io)

---

*Deployed on GCP — April 2026 | Aalto University*
