# frozen_string_literal: true

module Facter
  module Resolvers
    module Linux
      class Networking < BaseResolver
        init_resolver

        class << self
          private

          def post_resolve(fact_name, _options)
            @fact_list.fetch(fact_name) { retrieve_network_info(fact_name) }

            @fact_list[fact_name]
          end

          def retrieve_network_info(fact_name)
            add_info_from_socket_reader
            add_info_from_routing_table
            retrieve_primary_interface
            Facter::Util::Resolvers::Networking.expand_main_bindings(@fact_list)
            add_flags
            @fact_list[fact_name]
          end

          def add_info_from_socket_reader
            @fact_list[:interfaces] = Facter::Util::Linux::SocketParser.retrieve_interfaces(log)
            mtu_indexes_and_aliases = interfaces_mtu_index_and_alias

            @fact_list[:interfaces].each_pair do |interface_name, iface|
              index(interface_name, mtu_indexes_and_aliases, iface)
              ifalias(interface_name, mtu_indexes_and_aliases, iface)
              mtu(interface_name, mtu_indexes_and_aliases, iface)
              dhcp(interface_name, mtu_indexes_and_aliases, iface)
              operstate(interface_name, iface)
              physical(interface_name, iface)
              linkspeed(interface_name, iface)
              duplex(interface_name, iface)

              @log.debug("Found interface #{interface_name} with #{@fact_list[:interfaces][interface_name]}")
            end
          end

          def interfaces_mtu_index_and_alias
            mtu_indexes_and_aliases = {}

            output, stderr = Facter::Core::Execution.execute_command('ip --json link show', on_fail: nil, logger: log)
            if output.nil? || !stderr.empty?
              # ip implementation doesn't support --json, falling back to legacy parsing
              # if exit code is != 0 it does not return nil, so we need to be sure stderr is not empty
              output = Facter::Core::Execution.execute('ip --oneline link show', logger: log)
              output.each_line do |line|
                next unless line.include?('mtu')

                parse_ip_link_legacy_output(line, mtu_indexes_and_aliases)
              end
            else
              JSON.parse(output).each do |iface|
                name = iface['ifname']
                mtu_indexes_and_aliases[name] = {
                  index: iface['ifindex'],
                  mtu: iface['mtu'],
                  alias: iface['ifalias']
                }
              end
            end

            mtu_indexes_and_aliases
          end

          def operstate(interface_name, iface)
            state = Facter::Util::FileHelper.safe_read("/sys/class/net/#{interface_name}/operstate", nil)
            iface[:operational_state] = state.strip if state
          end

          def physical(ifname, iface)
            iface[:physical] = File.exist?("/sys/class/net/#{ifname}/device") || false
          end

          def duplex(interface_name, iface)
            return unless iface[:physical]

            # not all interfaces support this, wifi for example causes an EINVAL (Invalid argument)
            begin
              plex = Facter::Util::FileHelper.safe_read("/sys/class/net/#{interface_name}/duplex", nil)
              iface[:duplex] = plex.strip if plex
            rescue StandardError => e
              @log.debug("Failed to read '/sys/class/net/#{interface_name}/duplex': #{e.message}")
            end
          end

          def linkspeed(interface_name, iface)
            return unless iface[:physical]

            # not all interfaces support this, wifi for example causes an EINVAL (Invalid argument)
            begin
              speed = Facter::Util::FileHelper.safe_read("/sys/class/net/#{interface_name}/speed", nil)
              iface[:speed] = speed.strip.to_i if speed
            rescue StandardError => e
              @log.debug("Failed to read '/sys/class/net/#{interface_name}/speed': #{e.message}")
            end
          end

          def parse_ip_link_legacy_output(line, mtu_indexes_and_aliases)
            mtu = line.match(/mtu (\d+)/)&.captures&.first&.to_i
            index_tokens = line.split(':')
            index = index_tokens[0].strip&.to_i
            # vlans are displayed as <vlan_name>@<physical_interface>
            name = index_tokens[1].split('@').first.strip
            ifalias = line.match(/alias ([^\\]+?)\s*(?:\\|$)/)&.captures&.first
            mtu_indexes_and_aliases[name] = { index: index, mtu: mtu, alias: ifalias }
          end

          def index(interface_name, mtu_indexes_and_aliases, iface)
            index = mtu_indexes_and_aliases.dig(interface_name, :index)
            iface[:index] = index unless index.nil?
          end

          def ifalias(interface_name, mtu_indexes_and_aliases, iface)
            ifalias = mtu_indexes_and_aliases.dig(interface_name, :alias)
            iface[:alias] = ifalias unless ifalias.nil?
          end

          def mtu(interface_name, mtu_indexes_and_aliases, iface)
            mtu = mtu_indexes_and_aliases.dig(interface_name, :mtu)
            iface[:mtu] = mtu unless mtu.nil?
          end

          def dhcp(interface_name, mtu_indexes_and_aliases, iface)
            dhcp = Facter::Util::Linux::Dhcp.dhcp(interface_name, mtu_indexes_and_aliases.dig(interface_name, :index), log)
            iface[:dhcp] = dhcp unless dhcp.nil?
          end

          def add_info_from_routing_table
            routes4, routes6 = Facter::Util::Linux::RoutingTable.read_routing_table(log)
            compare_ips(routes4, :bindings)
            compare_ips(routes6, :bindings6)
          end

          def add_flags
            flags = Facter::Util::Linux::IfInet6.read_flags
            flags.each_pair do |iface, ips|
              next unless @fact_list[:interfaces].key?(iface)

              ips.each_pair do |ip, ip_flags|
                next unless @fact_list[:interfaces][iface].key?(:bindings6)

                @fact_list[:interfaces][iface][:bindings6].each do |binding|
                  next unless binding[:address] == ip

                  binding[:flags] = ip_flags
                end
              end
            end
          end

          def compare_ips(routes, binding_key)
            routes.each do |route|
              next unless @fact_list[:interfaces].key?(route[:interface])

              interface_data = @fact_list[:interfaces][route[:interface]]
              add_binding_if_missing(interface_data, binding_key, route)
            end
          end

          def add_binding_if_missing(interface_data, binding_key, route)
            interface_binding = interface_data[binding_key]

            if interface_binding.nil?
              interface_data[binding_key] = [{ address: route[:ip] }]
            elsif interface_binding.none? { |binding| binding[:address] == route[:ip] }
              interface_binding << { address: route[:ip] }
            end
          end

          def retrieve_primary_interface
            primary_helper = Facter::Util::Resolvers::Networking::PrimaryInterface
            primary_interface = primary_helper.read_from_proc_route
            primary_interface ||= primary_helper.read_from_ip_route
            primary_interface ||= primary_helper.find_in_interfaces(@fact_list[:interfaces])

            @fact_list[:primary_interface] = primary_interface
          end
        end
      end
    end
  end
end
