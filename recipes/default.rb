#
# Cookbook:: osrf_jenkins_agent
# Recipe:: default
#
# Copyright:: 2020, Open Source Robotics Foundation.
#
include_recipe 'osrf_jenkins_agent::security-patches'

linux_username = node['osrfbuild']['agent']['linux_username']
agent_homedir = "/home/#{linux_username}"

user linux_username  do
  shell "/bin/bash"
  home "#{agent_homedir}"
  manage_home true
end
sudo linux_username do
  user linux_username
  nopasswd true
  only_if { node['osrfbuild']['agent']['sudo_access'] }
end

apt_update "default" do
  action :periodic
  frequency 3600
end

# Needed to fix asan builds on Ubuntu 24.04
# https://github.com/gazebo-tooling/release-tools/issues/1354
sysctl 'vm.mmap_rnd_bits' do
  value 28
  action :apply
end

package 'openjdk-21-jre-headless'

include_recipe 'osrf_jenkins_agent::agent_build_tools' if node['osrfbuild']['agent']['install_agent_build_setup']

# TODO: how to read attributes from chef-osrf plugins into this cookbook
# swarm_client_version = node['jenkins-plugins']['swarm']
swarm_client_version = "3.49"
swarm_client_url = "https://repo.jenkins-ci.org/releases/org/jenkins-ci/plugins/swarm-client/#{swarm_client_version}/swarm-client-#{swarm_client_version}.jar"
swarm_client_jarfile_path = "#{agent_homedir}/swarm-client-#{swarm_client_version}.jar"

# Download swarm client program from url and install it to the jenkins-agent user's home directory.
remote_file swarm_client_jarfile_path do
  source swarm_client_url
  owner linux_username
  group linux_username
  mode '0444'
end

# Compose node name. Use ip if hostname is localhost otherwise use localhost
# value. Add nv intermediate word if gpu is present
jenkins_username = node['osrfbuild']['agent']['username']
node_make_jobs = 3 # TODO: find a better way of handling make_jobs
node_base_name = node['hostname'] == 'localhost' ? node['ipaddress'] : node['hostname']
node_labels = if node['osrfbuild']['agent']['labels']
                node['osrfbuild']['agent']['labels'].dup
              else
                Array.new
              end
node_name = "linux-#{node_base_name}.#{node['lsb']['codename']}"

if has_nvidia_support?
  node_name = "linux-#{node_base_name}.nv.#{node['lsb']['codename']}"
  # TODO: do not assume nvidia machines are powerful
  node_make_jobs = 5
  if node['osrfbuild']['agent']['auto_generate_labels']
    %w[gpu-reliable gpu-nvidia large-memory large-disk].each do |label|
      node_labels << label unless node_labels.include? label
    end
  end
end

# override node name if a nodename was given
node_name = node['osrfbuild']['agent']['nodename'] if node['osrfbuild']['agent']['nodename']

agent_jenkins_user = search('osrfbuild_jenkins_users', "username:#{jenkins_username}").first
raise "No databag found for username:#{jenkins_username} in data_bags" if agent_jenkins_user.nil?()

template '/etc/default/jenkins-agent' do
  source 'jenkins-agent.env.erb'
  variables Hash[
    java_args: node['osrfbuild']['agent']['java_args'],
    jarfile: swarm_client_jarfile_path,
    jenkins_url: node['osrfbuild']['agent']['jenkins_url'],
    username: jenkins_username,
    name: node_name,
    description: node['osrfbuild']['agent']['description'],
    executors: node['osrfbuild']['agent']['executors'],
    user_home: agent_homedir,
    labels: node_labels.join(' '),
    make_jobs: node_make_jobs,
  ]
  notifies :restart, 'service[jenkins-agent]'
end

directory '/etc/jenkins-agent'
file '/etc/jenkins-agent/token' do
  sensitive true
  content agent_jenkins_user['password']
  mode '0640'
  owner 'root'
  group linux_username
end

template '/etc/systemd/system/jenkins-agent.service' do
  source 'jenkins-agent.service.erb'
  variables Hash[
    service_name: 'jenkins-agent',
    username: linux_username,
  ]
  notifies :run, 'execute[systemctl-daemon-reload]', :immediately
  notifies :restart, 'service[jenkins-agent]'
end

execute 'systemctl-daemon-reload' do
  command 'systemctl daemon-reload'
  action :nothing
end

service 'jenkins-agent' do
  action ['test'].include?(node.chef_environment) ? [:enable] : [:enable, :start]
end
