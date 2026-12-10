Table of Contents
=================

* [Table of Contents](#table-of-contents)
* [Introduction](#introduction)
  * [Objective](#objective)
  * [Architecture](#architecture)
* [Bootstrap](#bootstrap)
  * [Source your openrc](#source-your-openrc)
  * [Clone this repo](#clone-this-repo)
  * [tofu](#tofu)
  * [Start instances](#start-instances)
  * [SSH into instances](#ssh-into-instances)
* [k8s\-0](#k8s-0)
  * [k3s](#k3s)
  * [k9s](#k9s)
  * [plik](#plik)
  * [config\.yaml](#configyaml)
  * [frep](#frep)
* [compute\-x and network\-x](#compute-x-and-network-x)
  * [logs](#logs)
  * [playbook](#playbook)
* [Test your OpenStack deployment](#test-your-openstack-deployment)
  * [openrc\_admin](#openrc_admin)
  * [clouds\.yaml](#cloudsyaml)
  * [Keystone](#keystone)
  * [Glance](#glance)
  * [Neutron](#neutron)
  * [Nova](#nova)
  * [Manila](#manila)
  * [Designate](#designate)
  * [Skyline](#skyline)
  * [Garage (S3)](#garage-s3)
  * [Tempest](#tempest)
    * [Without an external network](#without-an-external-network)
  * [In case of error \- debugging](#in-case-of-error---debugging)
  * [Collect and centralize logs](#collect-and-centralize-logs)
* [Populate your OpenStack with default values](#populate-your-openstack-with-default-values)
* [Notes](#notes)

# Introduction

## Objective

Main objective is to create a small OpenStack infrastructure within an OVH public cloud project (which is also run by OpenStack by the way :p So we will create an OpenStack over OpenStack).

## Architecture

```
                   ┌─────────────────────────────────────────────────┐
                   │       k8s-0  (control plane)                    │
          ssh      ├───┐                                             │
      ───────────► │ E │   ┌──────────┐     ┌──────────┐             │
 you               │ N │   │ neutron  │     │ mysql    │             │
         http      │ S │   └──────────┘     └──────────┘             │
      ───────────► │ 3 │                                   Using:    │
                   ├───┘   ┌──────────┐     ┌──────────┐   -kubectl  │
                   │       │ nova     │     │ rabbit   │   -ansible  │
                   │       └──────────┘     └──────────┘             │
                   │                                                 │
                   │       ┌──────────┐     ┌──────────┐             │
                   │       │ keystone │     │ skyline  │             │
                   │       └──────────┘     └──────────┘             │
                   │                                                 │
                   │       ┌──────────┐     ┌──────────┐             │
                   │       │ glance   │     │ ...      │             │
                   │       └──────────┘     └──────────┘             │
                   │                                                 │
                   └─────────────────────────────────────────────────┘

                   ┌─────────────────────────────────────────────────┐
                   │        compute-0 (data plane)                   │
          ssh      ├───┐                                             │
 you  ───────────► │ E │    ┌─────────────────────┐                  │
                   │ N │    │    neutron agents   │        Using:    │
                   │ S │    └─────────────────────┘        -ansible  │
                   │ 3 │                                             │
                   ├───┘    ┌─────────────────────┐                  │
                   │        │     nova compute    │                  │
                   │        └─────────────────────┘                  │
         ┌───┐     │                                                 │
         │   │     ├───┐    ┌─────────────────────┐                  │
         │ v │     │ E │    │     openvswitch     │                  │
inter    │ R │     │ N │    └─────────────────────┘                  │
net ─────┤ a ├─────┤ S │                                             │
         │ c │     │ 4 │                                             │
         │ k │  ▲  ├───┘                                             │
         │   │  │  │                                                 │
         └───┘  │  └─────────────────────────────────────────────────┘
                │
                └─ Instances public access with /28 network block
                                routed in vRack (vlan 0)

                   ┌─────────────────────────────────────────────────┐
                   │        network-0 (data plane)                   │
          ssh      ├───┐                                             │
 you  ───────────► │ E │    ┌─────────────────────┐                  │
                   │ N │    │    neutron agents   │        Using:    │
                   │ S │    └─────────────────────┘        -ansible  │
                   │ 3 │                                             │
                   ├───┘                                             │
                   │                                                 │
         ┌───┐     │                                                 │
         │   │     ├───┐    ┌─────────────────────┐                  │
         │ v │     │ E │    │     openvswitch     │                  │
inter    │ R │     │ N │    └─────────────────────┘                  │
net ─────┤ a ├─────┤ S │                                             │
         │ c │     │ 4 │                                             │
         │ k │  ▲  ├───┘                                             │
         │   │  │  │                                                 │
         └───┘  │  └─────────────────────────────────────────────────┘
                │
                └─ Routers public access with /28 network block
                                routed in vRack (vlan 0)
```

All nodes (k8s, compute-x, network-x) will have a public IP and be accessible from internet.

`k8s` server will be used to host OpenStack control plane (mostly API, database, queues, schedulers, etc.).

Each OpenStack service will be started in a container, orchestrated using kubernetes (k3s).

`compute` server will be used to host OpenStack data plane (mostly nova compute and neutron agents (L2 and L3)).

`compute` will also have an extra network interface connected to a vRack (using vlan 0).

`network` server will be used for `dvr_snat` and `dhcp`. As of today, OpenStack does not support having DVR with SNAT on computes.

See: https://docs.openstack.org/neutron/latest/admin/deploy-ovs-ha-dvr.html#network-node

And bug: https://bugs.launchpad.net/neutron/+bug/1934666

In this vRack, a routed network acquired from OVHcloud will give the possibility to create a flat external network.

Instances and routers will be able to use this flat network to reach internet.

# Bootstrap

## Source your openrc
You need an OpenStack account to continue, source the `openrc` file now:
```bash
source openrc
```

## Clone this repo
```bash
git clone https://github.com/arnaudmorin/bootstrap-openstack-k8s.git
cd bootstrap-openstack-k8s
```

## tofu

Install `tofu` if not yet done, see here: [https://opentofu.org/docs/intro/install/standalone/](https://opentofu.org/docs/intro/install/standalone/)

## Start instances

Tofu configuration assume the existence of a ``public`` network, if you do not have it you create it using the following commands
```bash
openstack network create public --disable-port-security --provider-network-type=vrack --provider-segment=0
openstack subnet create --no-dhcp --gateway none --subnet-range 192.168.0.0/24 --network public --dns-nameserver 0.0.0.0 192.168.0.0/24
```

Open the tofu folder and apply the config

```bash
cd tofu/
tofu init
tofu apply -var 'public_keys=["ssh-ed25519 AAAA... you@laptop"]'
```

`public_keys` lists the SSH public keys allowed to log in as root on every node (at least one).

Only `admin_cidrs` can reach the nodes with ssh and mosh. By default, it is the public IP of the machine
running tofu (from https://ip.arnaudmorin.fr); set it if you connect from elsewhere:
`tofu apply -var 'admin_cidrs=["203.0.113.4/32"]'`.
The nodes trust each other, and only the APIs (80/443) and consoles (6080/6082/6083) on k8s-0 are public
(restrict them with `user_cidrs`).

This will create 6 instances:

* k8s-0
* compute-0
* compute-1
* network-0
* network-1

### Messaging backend

By default, OpenStack services talk through RabbitMQ.
To use [BlazingMQ](https://github.com/bloomberg/blazingmq) instead:

```bash
tofu apply -var messaging=bmq
```

This deploys the BlazingMQ broker (`k8s/blazingmq.yaml.in`) instead of RabbitMQ, and points every
service (and the compute/network nodes) to it, see `messaging` and `transport_url` in
`config/config.yaml`. It relies on the BlazingMQ driver of the
[oslo.messaging fork](https://github.com/arnaudmorin/oslo.messaging) installed in the images and packages.

The broker requires the `openstack` user and the deployment password (BASIC authentication, anonymous clients
are refused). Its NodePort (30674), used by the compute/network nodes, only accepts TLS: tofu generates a
certificate authority and the broker certificate, and the nodes verify the broker with the CA
(`/etc/blazingmq/ca.pem`, `[oslo_messaging_bmq] ssl_ca_file`). Inside k8s, the services use the plain listener,
like RabbitMQ.

Authentication and TLS rely on forks, until they are merged upstream:
[blazingmq](https://github.com/arnaudmorin/blazingmq/tree/tls) for the broker, and
[blazingmq-sdk-python](https://github.com/arnaudmorin/blazingmq-sdk-python/tree/secure) for the client.

The certificates come from the `tls` provider: run `tofu init` again after updating.

### Master branch

On the `master` branch, everything runs from the master branch of each OpenStack project:
- k8s-0 builds the images itself, from the master branch of `openstack-docker`
  (`build-for-k3s.sh`). Building takes a while; logs land in `/var/log/build-<image>.log`.
- the compute and network nodes install nova and neutron from source instead of the debs
  (`ansible/install-from-source.yaml`).

### Testing a branch

The nodes clone this repository from GitHub, on the branch named after `openstack_version` (e.g. `2026.2`).
To test changes before merging them, push them to another branch and deploy it with:

```bash
tofu apply -var bootstrap_branch=my-branch
```


`tofu` is used to deploy all nodes, and a cloud-init postinstall script is then executed to install everything.

Welcome to my lazy world!

The postinstall scripts may take some time to run (around 5 minutes).
You can check if the scripts are finished by checking the ``/var/log/postinstall.log`` (the last line must be a "done").

The scripts are the equivalent of the following sections up to this [one](#populate-your-openstack-with-default-values)

You can take a look at what is done on the servers by throwing an eye in [tofu/userdata](/tofu/userdata)

## SSH into instances

Grab your instances:

```bash
tofu output
```

You should be able to ssh all instances with any key from `public_keys`:
```bash
ssh root@ip             # replace ip with the real server IP
```

The nodes reach each other with a separate ed25519 key generated by tofu (`/root/.ssh/id_ed25519` on every node).

# k8s-0

> NOTE: if not specified, all commands must be run as root: `sudo su -`

## k3s

 On the `k8s-0` instance, you will have `k3s` and few other tools to have a full `kubernetes` cluster.
 See https://k3s.io/ for more info.

You can take a look at kube resources using:

```bash
k get all
```

## k9s

You may want to use k9s in the future, let's install it now
```bash
k9s
```

## plik
`plik` is a tool to upload files to a remote URL.
It's useful to easily transfer files a from a system to another.

```bash
plik -h
```

## config.yaml

You should have a `config.yaml` file:

```bash
# Review config, eventually amend it if you want
# but remember that any change here may need to be also done on compute/network nodes
cat bootstrap-openstack-k8s/config/config.yaml
```

## frep
`frep` is a tool to generate files from templates. Its re-using the `go` templating language.

We will use `frep` to transform k8s templates into manifests.

I did not wanted to use `helm` for this because it's heavy and more difficult to understand.

`frep` is much more simpler.

```bash
frep -h
# We will use frep more a little bit later
```

More info here: https://github.com/subchen/frep

Here are few commands that you may need to rely on if you modify the kubernetes templates.

> Note that you do not need to execute any of this for now, because it's already done by cloud-init :)

```bash
cd bootstrap-openstack-k8s
frep k8s/mysql.yaml.in:- --load config/config.yaml --env db_name=keystone | kubectl apply -f -
frep k8s/mysql.yaml.in:- --load config/config.yaml --env db_name=nova | kubectl apply -f -
frep k8s/mysql.yaml.in:- --load config/config.yaml --env db_name=placement | kubectl apply -f -
frep k8s/mysql.yaml.in:- --load config/config.yaml --env db_name=neutron | kubectl apply -f -
frep k8s/mysql.yaml.in:- --load config/config.yaml --env db_name=glance | kubectl apply -f -
frep k8s/mysql.yaml.in:- --load config/config.yaml --env db_name=skyline | kubectl apply -f -
frep k8s/mysql.yaml.in:- --load config/config.yaml --env db_name=mistral | kubectl apply -f -
frep k8s/mysql.yaml.in:- --load config/config.yaml --env db_name=octavia | kubectl apply -f -
frep k8s/mysql.yaml.in:- --load config/config.yaml --env db_name=barbican | kubectl apply -f -
frep k8s/mysql.yaml.in:- --load config/config.yaml --env db_name=designate | kubectl apply -f -
frep k8s/mysql.yaml.in:- --load config/config.yaml --env db_name=manila | kubectl apply -f -
# or k8s/blazingmq.yaml.in, if messaging is bmq
frep k8s/rabbit.yaml.in:- --load config/config.yaml | kubectl apply -f -
frep k8s/keystone.yaml.in:- --load config/config.yaml | kubectl apply -f -
frep k8s/glance.yaml.in:- --load config/config.yaml | kubectl apply -f -
frep k8s/placement.yaml.in:- --load config/config.yaml | kubectl apply -f -
frep k8s/neutron.yaml.in:- --load config/config.yaml | kubectl apply -f -
frep k8s/nova.yaml.in:- --load config/config.yaml | kubectl apply -f -
frep k8s/skyline.yaml.in:- --load config/config.yaml | kubectl apply -f -
frep k8s/mistral.yaml.in:- --load config/config.yaml | kubectl apply -f -
frep k8s/manila.yaml.in:- --load config/config.yaml | kubectl apply -f -
frep k8s/designate.yaml.in:- --load config/config.yaml | kubectl apply -f -
```

# compute-x and network-x

## logs
You should not have anything to do on the compute or network node, but you can take a look at the agents logs:

```bash
lnav /var/log/nova-compute.log
lnav /var/log/neutron-openvswitch-agent.log
lnav /var/log/neutron-l3-agent.log
lnav /var/log/neutron-metadata-agent.log
lnav /var/log/neutron-dhcp-agent.log
```

## playbook

All `OpenStack` services running on the compute are going to be executed outside of `kubernetes` (`kubernetes` is installed only on `k8s-0` node, not on the `compute-0`).

To install them, we rely on a playbook.

You can re-run the playbook if needed:

```bash
cd bootstrap-openstack-k8s
ansible-playbook ansible/bootstrap-compute.yaml
# or
ansible-playbook ansible/bootstrap-network.yaml
```

# Test your OpenStack deployment
## openrc_admin

You should have an `openrc_admin` file to access your `OpenStack` cluster as an administrator.
Source this file:
```bash
source /root/openrc_admin
```

## clouds.yaml

The same credentials are also in `/root/.config/openstack/clouds.yaml`, with one cloud per user: `admin`, `demo` and `octavia`.
`extra/add-project.sh` adds an entry for each new project.

Pick a cloud instead of sourcing an openrc file:
```bash
export OS_CLOUD=admin
# or, for a single command
openstack --os-cloud demo server list
```

Do not mix both in the same shell: the `OS_*` variables from an openrc file override the values from `clouds.yaml`.

Now try each element of your `OpenStack`

## Keystone
```bash
openstack token issue
```
Which should give you something like:
```bash
# This command is doing an API call against `keystone` and should give you something like:
+------------+----------------------------------------+
| Field      | Value                                  |
+------------+----------------------------------------+
| expires    | 2021-11-05T21:35:40+0000               |
| id         | gAAAAABhhZWc-f-TGVV2NNqN03KXLpgIDmBD2f |
| project_id | 966629a3e2f34ad996d0ec8d57f6a1bd       |
| user_id    | fd6a41322bdc4941ae74354697fcc2db       |
+------------+----------------------------------------+
```
If you have your token, it means `keystone` is good!

## Glance
```bash
openstack image list
# This will do an API call against `glance` API
```
If this is answering an empty line, you're good! (you don't have any image yet)

## Neutron

```bash
openstack network list
# This will do an API call against `neutron` API
```
If this is answering an empty line, you're good! (you don't have any network yet)

## Nova

```bash
openstack server list
# This will do an API call against `nova` API
```
If this is answering an empty line, you're good! (you don't have any instance yet)

## Manila

Manila uses the LVM driver: shares are LVs of a sparse file on k8s-0, exported
by its NFS server on the storage network (`172.22.0.5`), so they can be mounted
from the computes, not from instances.

```bash
openstack share create NFS 1 --name share1
openstack share access create share1 ip 172.22.0.0/16
openstack share export location list share1
# on a compute
mount -t nfs 172.22.0.5:/var/lib/manila/mnt/share-xxx /mnt
```

## Designate

Designate uses a bind9 pod, reachable from k8s-0 only (`10.43.0.53`).

```bash
openstack zone create --email admin@example.com example.com.
openstack recordset create --type A --record 192.0.2.10 example.com. www
dig @10.43.0.53 www.example.com
```

## Skyline

Skyline is a web interface, so you should browse the page.

http://skyline.${ip}.xip.opensteak.fr

> Note that you can grab your skyline URI by listing the kube ingress: `k get ingress`

## Garage (S3)

`Garage` provides an S3-compatible object storage API.

The S3 endpoint is available at:

http://s3.${ip}.xip.opensteak.fr

A web UI to browse buckets/objects and manage keys is available at:

http://s3ui.${ip}.xip.opensteak.fr

> Login with user `admin` and the password from your `config/config.yaml`.

At bootstrap, a default access key (`my-app`) and bucket (`my-bucket`) are created, and the credentials are stored on `k8s-0` in `/root/garagerc`. Source it to use any S3 client (the region is `RegionOne`):

```bash
source /root/garagerc
aws s3 ls
aws s3 cp myfile s3://my-bucket/
```

You can create additional keys and buckets if needed (run on `k8s-0` as root):

```bash
k exec deploy/garage -- /garage key create another-app
k exec deploy/garage -- /garage bucket create another-bucket
k exec deploy/garage -- /garage bucket allow --read --write another-bucket --key another-app
```

> The node layout, default key and bucket are set up automatically at bootstrap. You can check the cluster status with: `k exec deploy/garage -- /garage status`

For reference, here are the commands cloud-init runs to set this up (the garage image is built `FROM scratch`, so we drive the `/garage` binary with `kubectl exec`).

> Note that you do not need to execute any of this for now, because it's already done by cloud-init :)

```bash
# Assign the one-time node layout (a fresh garage node serves no S3 without it)
node=$(k exec deploy/garage -- /garage node id -q | cut -d@ -f1)
k exec deploy/garage -- /garage layout assign -z dc1 -c 10G $node
k exec deploy/garage -- /garage layout apply --version 1

# Create the default access key and bucket
k exec deploy/garage -- /garage key create my-app
k exec deploy/garage -- /garage bucket create my-bucket
k exec deploy/garage -- /garage bucket allow --read --write my-bucket --key my-app
```

## Tempest

For an automated integration test of your deployment, run the [Tempest](https://docs.openstack.org/tempest/latest/) smoke suite from `k8s-0` (as root):

```bash
cd bootstrap-openstack-k8s
bash tempest/run-tests.sh
```

The first run installs a `tempest` + `python-tempestconf` + `neutron-tempest-plugin` + `mistral-tempest-plugin` + `manila-tempest-plugin` + `designate-tempest-plugin` venv in `/opt/tempest` (takes a few minutes), then:

* auto-generates `tempest.conf` by discovering the running cloud from `/root/openrc_admin`,
* runs `tempest run --smoke`, a fast, core subset covering keystone / nova / neutron / glance.

You can scope the run by passing arguments through to `tempest run`, for example:

```bash
bash tempest/run-tests.sh --regex tempest.api.compute
bash tempest/run-tests.sh --regex tempest.api.identity.v3
bash tempest/run-tests.sh --regex mistral_tempest_tests   # mistral specific because there is no smoke on mistral for now
```

The workspace (config, results, logs) lives in `/root/tempest-workspace` (`etc/tempest.conf`, `.stestr/`).

### Without an external network

Tempest can run before any external network is created (see `create_network_public` in [Populate your OpenStack with default values](#populate-your-openstack-with-default-values)).
There is then no floating IP to reach the servers, and `run-tests.sh` detects it (`openstack network list --external` is empty):

* `tempest.conf` is generated with `validation.run_validation = false`: tests do not ssh into the servers, and the tests which need it are skipped,
* the default smoke run excludes the neutron plugin tests which create floating IPs anyway (`test_tag.TagFloatingIpTestJSON` and `test_tag.TagFilterFloatingIpTestJSON`).

When you pass your own arguments (e.g. `--regex`), nothing is excluded: tests which need a floating IP fail. Exclude them yourself, for example:

```bash
bash tempest/run-tests.sh --regex neutron_tempest_plugin.api --exclude-regex 'FloatingIp'
```

`tempest.conf` is only generated once: after adding an external network, regenerate it to run the validation tests again:

```bash
bash tempest/run-tests.sh --recreate
```

## In case of error - debugging

If something failed, this is perhaps due to a race condition during deployment.

So you can rollout restart some services.

Most of the issue will appear on nova side:

```bash
k rollout restart deployment/nova-api
k rollout restart deployment/nova-metadata-api
```

You may also have to re-execute some jobs, such as `nova init`.

You can either do it from nova-api pod, or delete and recreate the related job.

To make sure that this is the root cause of your issue, you can connect on the DB:

```bash
k exec -it mysql-89d76b8-qtx2j -- mysql -u root -p
```

You can also check the logs:

```bash
k logs nova-api-b6995b597-xmvfm    # replace nova-api-b6995b597-xmvfm with your pod name, you can get it with: k get pods | grep nova
```

One of the most common race condition is the failure on nova db sync.

The nova db sync and cell setup run in the `nova-init` init container of the
`nova-api` deployment (idempotent). You can re-run it simply by restarting the
deployment:
```bash
k rollout restart deployment/nova-api
```

## Collect and centralize logs

If you want to collect and analyze `OpenStack` logs in a centralized way, I created a `alloy`/`loki`/`grafana` stack that can be deployed with:

```bash
frep k8s/loki.yaml.in:- --load config/config.yaml | kubectl apply -f -
```

# Populate your OpenStack with default values

Back on your `k8s-0` node, as root:
```sh
# Be root if not already done
sudo su -
# Source helper functions
source /root/helper

# Following actions are done as admin
source /root/openrc_admin
create_flavors
create_image_cirros
create_image_debian
# Before running this one, adjust the parameters with your network settings
# If you need to buy an IPFO block, check the tool in order-ipfo/ folder
# For VeryTechTrip event, you should have received a START and END values
create_network_public START END

# Following actions are done as demo
source /root/openrc_demo
create_network_private
create_rules
create_key
create_server_public

# After creating your first public server, you can grab it's ip with:
openstack server list

# To login:
ssh cirros@ip_of_server         # password is gocubsgo

# If you dont have a real public IP, you can reach the console using the serial and osconsole
osconsole_search p1
# More info about osconsole: https://github.com/arnaudmorin/osconsole
```

# Notes

If you decide to add more `k8s-x` and `compute-x` nodes, this is very easy, just edit the ``tofu/main.tf`` file and run ``tofu apply`` again.

To let k3s on other nodes join the first one, just use something like this:

```
export K3S_TOKEN='xxxyyyy'    # retrieve from master node with: cat /var/lib/rancher/k3s/server/node-token
export K3S_URL='https://ip_first_node:6443'
curl -sfL https://get.k3s.io | sh -
```

> Note that you may need to tweak a little bit the postinstall to avoid the new `k8s` nodes to start a complete new `OpenStack` (e.g. disable the `user-data`)
