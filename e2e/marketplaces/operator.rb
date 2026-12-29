# frozen_string_literal: true

# Stands for the operator of the installation, who runs the commands of the
# guides in a container of it (docs/marketplaces.md). A test asks for one with
# { command, values } and gets { status, said }: how it ended and what it printed.
# Only what COMMANDS names is run, with these variables and no shell.
require 'json'
require 'open3'
require 'socket'

Encoding.default_external = Encoding::UTF_8

COMMANDS = { 'inclamo:erasure:marketplace_author' => %w[CONNECTION NAME ENTRY CONFIRM] }.freeze

def asked(client)
  client.gets
  length = 0
  while (line = client.gets&.strip) && !line.empty?
    name, value = line.split(':', 2)
    length = value.to_i if name.casecmp?('content-length')
  end
  length.zero? ? {} : JSON.parse(client.read(length))
end

def run(command, values)
  variables = values.to_h { |name, value| [name, value.to_s] }
  return ['422 Unprocessable Content', { error: 'not a command of the operator' }] unless (variables.keys - COMMANDS.fetch(command, [])).empty? && COMMANDS.key?(command)

  said, ended = Open3.capture2e(variables, 'bundle', 'exec', 'rake', command)
  ['200 OK', { status: ended.exitstatus, said: said }]
end

server = TCPServer.new('0.0.0.0', Integer(ENV.fetch('PORT')))
loop do
  client = server.accept
  begin
    wanted = asked(client)
    status, answer = run(wanted['command'], wanted['values'] || {})
    body = answer.to_json
    client.write("HTTP/1.1 #{status}\r\nContent-Type: application/json\r\nContent-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n#{body}")
  rescue JSON::ParserError, SystemCallError => e
    warn("operator: #{e.class}")
  ensure
    client.close
  end
end
