# Adding Custom Tests to Metal3 Dev Environment

This guide explains how the Metal3 test framework works and how to add your own tests. Written based on hands-on experience with metal3-dev-env.

---

## How the test framework works

Every test in metal3-dev-env is triggered by an `ACTION` string passed to `tests/run.sh`. The flow is:

```
your_script.sh
  └── sets ACTION="your_action"
  └── calls tests/run.sh
        └── runs Ansible playbook tests/main.yml
              └── imports role: run_tests
                    └── tasks/main.yml checks ACTION against vars
                          └── includes your task file
```

The key file is `tests/roles/run_tests/vars/main.yml` — it defines lists of actions that map to task groups. For example:

```yaml
verify_actions:
- "verify"
- "verify_bmh_hardware"   # your custom action
```

And `tasks/main.yml` uses `when:` conditions to include the right task file:

```yaml
- name: Verify BMH hardware profiles
  include_tasks: verify_bmh_hardware.yml
  when: v1aX_integration_test_action == "verify_bmh_hardware"
```

---

## File structure for a new test

Every new test requires 4 things:

```
tests/
├── roles/run_tests/
│   ├── tasks/
│   │   └── your_test.yml          # 1. The actual test logic (Ansible tasks)
│   └── vars/
│       └── main.yml               # 2. Register your action name here
├── scripts/
│   └── your_test.sh               # 3. Trigger script
└── main.yml                       # 4. Add include_tasks entry here
```

---

## Step-by-step: Adding a new test

### Step 1 — Write the task file

Create `tests/roles/run_tests/tasks/your_test.yml`.

Use these Ansible modules for Metal3 testing:

| Module | Use case |
|---|---|
| `k8s_info` | Read Kubernetes objects (BMH, Machine, Cluster) |
| `assert` | Validate conditions, fail with clear messages |
| `debug` | Print info during test run |
| `k8s` | Create or modify Kubernetes objects |
| `pause` | Wait between operations |

Example skeleton:

```yaml
---
- name: Get all BareMetalHosts
  k8s_info:
    api_version: metal3.io/v1alpha1
    kind: BareMetalHost
    namespace: "{{ NAMESPACE }}"
  register: bmh_list

- name: Assert condition
  assert:
    that:
      - my_condition is true
    fail_msg: "Clear description of what failed"
    success_msg: "Clear description of what passed"

- name: Print result
  debug:
    msg: "Result: {{ some_variable }}"
```

### Step 2 — Register the action in vars

Open `tests/roles/run_tests/vars/main.yml` and add your action to the appropriate list at the bottom of the file.

Available lists and when to use them:

| List | When to add your action |
|---|---|
| `verify_actions` | Your test only reads/verifies, doesn't change anything |
| `provision_actions` | Your test provisions resources |
| `deprovision_cluster_actions` | Your test tears down resources |
| `cleanup_actions` | Your test cleans up after everything |

Example — add to verify_actions:

```yaml
verify_actions:
- "ci_test_provision"
- "pivoting"
- "verify"
- "your_action_name"    # add here
```

### Step 3 — Add the include to main.yml

Open `tests/roles/run_tests/tasks/main.yml` and add at the end:

```yaml
- name: Your test description
  include_tasks: your_test.yml
  when: v1aX_integration_test_action == "your_action_name"
```

### Step 4 — Create the trigger script

Create `tests/scripts/your_test.sh`:

```bash
#!/bin/bash
METAL3_DIR="$(dirname "$(readlink -f "${0}")")/../.."
export ACTION="your_action_name"
"${METAL3_DIR}"/tests/run.sh
```

Make it executable:

```bash
chmod +x tests/scripts/your_test.sh
```

### Step 5 — Run your test

```bash
./tests/scripts/your_test.sh
```

---

## Example: verify_bmh_hardware test

This test verifies all BareMetalHosts have valid hardware profiles after Ironic inspection.

**Use case:** In production, before provisioning expensive workloads onto bare metal, you want to confirm Ironic successfully discovered the hardware — CPU architecture, core count, NIC configuration. This catches cases where inspection failed silently.

**File:** `tests/roles/run_tests/tasks/verify_bmh_hardware.yml`

```yaml
---
- name: Get all BareMetalHosts
  k8s_info:
    api_version: metal3.io/v1alpha1
    kind: BareMetalHost
    namespace: "{{ NAMESPACE }}"
  register: bmh_list

- name: Verify all BMHs have completed inspection
  assert:
    that:
      - item.status.provisioning.state in ['available', 'provisioned']
      - item.status.errorCount == 0
      - item.status.hardware is defined
    fail_msg: "BMH {{ item.metadata.name }} failed hardware verification"
    success_msg: "BMH {{ item.metadata.name }} passed hardware verification"
  loop: "{{ bmh_list.resources }}"

- name: Verify CPU architecture on all BMHs
  assert:
    that:
      - item.status.hardware.cpu.arch == "x86_64"
      - item.status.hardware.cpu.count >= 1
    fail_msg: "BMH {{ item.metadata.name }} CPU verification failed"
    success_msg: "BMH {{ item.metadata.name }} CPU: {{ item.status.hardware.cpu.arch }}, {{ item.status.hardware.cpu.count }} cores"
  loop: "{{ bmh_list.resources }}"

- name: Verify NICs are present on all BMHs
  assert:
    that:
      - item.status.hardware.nics | length >= 1
    fail_msg: "BMH {{ item.metadata.name }} has no NICs"
    success_msg: "BMH {{ item.metadata.name }} has {{ item.status.hardware.nics | length }} NIC(s)"
  loop: "{{ bmh_list.resources }}"

- name: Print hardware summary
  debug:
    msg: >
      BMH: {{ item.metadata.name }} |
      State: {{ item.status.provisioning.state }} |
      CPU: {{ item.status.hardware.cpu.count }}x {{ item.status.hardware.cpu.arch }}
      @ {{ item.status.hardware.cpu.clockMegahertz }}MHz |
      NICs: {{ item.status.hardware.nics | map(attribute='mac') | list }}
  loop: "{{ bmh_list.resources }}"
```

**Trigger script:** `tests/scripts/verify_bmh_hardware.sh`

```bash
#!/bin/bash
METAL3_DIR="$(dirname "$(readlink -f "${0}")")/../.."
export ACTION="verify_bmh_hardware"
"${METAL3_DIR}"/tests/run.sh
```

---

## Available variables

All variables from `tests/roles/run_tests/vars/main.yml` are available in your task files. Most useful ones:

| Variable | Value | Use |
|---|---|---|
| `NAMESPACE` | `metal3` | Namespace for all Metal3 resources |
| `CLUSTER_NAME` | `test1` | Target cluster name |
| `KUBERNETES_VERSION` | `v1.35.0` | K8s version being deployed |
| `IMAGE_OS` | `Ubuntu` | OS of target nodes |
| `IRONIC_HOST` | `172.22.0.2` | Ironic API endpoint |
| `IPAM_EXTERNALV4_POOL_RANGE_START` | `192.168.111.100` | Start of IP pool |
| `KUBECTL_ARGS` | `--kubeconfig=...` | Args to kubectl for target cluster |

---

## Tips

**Use `k8s_info` not `shell: kubectl`** — the `k8s_info` module returns structured data you can loop over and query with `json_query`. Raw kubectl output is harder to parse reliably.

**Always use `loop` for multi-node tests** — don't hardcode `node-0` or `node-1`. Loop over `bmh_list.resources` so your test works with any number of nodes.

**Use `retries` and `delay` for state checks** — Metal3 operations are async. If you're waiting for a state change, always use:
```yaml
retries: 50
delay: 10
until: condition is true
```

**Check `errorCount == 0`** — always assert this on BareMetalHosts. A host can be in `available` state but have accumulated errors from previous operations.

**Use `KUBECTL_ARGS`** for target cluster commands — the management cluster and target cluster have different kubeconfigs. Use `KUBECTL_ARGS` variable when running kubectl against the provisioned target cluster.

---

## Ideas for more tests

| Test name | What it checks |
|---|---|
| `verify_bmh_online` | All BMHs are powered on and reachable |
| `verify_ipam_pools` | IP pools have available addresses before provisioning |
| `verify_ironic_api` | Ironic API is responding correctly |
| `verify_provisioned_nodes` | Provisioned nodes have correct hostname format |
| `verify_firmware_settings` | BIOS settings match expected values (uses FirmwareSchema CRD) |
| `verify_network_config` | NICs have expected IP ranges assigned |

---

*metal3-kubernetes-lab — Ahmed Altuwaijari — Aalto University — April 2026*
