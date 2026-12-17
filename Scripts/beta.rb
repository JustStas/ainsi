# frozen_string_literal: true

require 'json'
require 'fileutils'
require 'tmpdir'
require 'spaceship'
require_relative 'testflight'

class BetaRelease
  PROJECT = 'Ainsi.xcodeproj/project.pbxproj'
  NOTES = File.expand_path('what-to-test.en-GB.txt', __dir__)

  def initialize(home: Dir.home)
    @root = File.join(home, '.config/ainsi/testflight')
    @state = File.join(@root, 'last-upload.json')
    @logs = File.join(home, 'Library/Logs/Ainsi/TestFlight')
    @archives = File.join(home, 'Library/Developer/Xcode/Archives')
  end

  def run(action)
    @config = JSON.parse(private_file('config.json'))
    if action == 'beta-status'
      connect(version_at('HEAD'))
      number = @flight.next_number
      puts "Next iOS build: #{number}"
      selected = ENV.key?('BUILD') ? Integer(ENV['BUILD'], 10) : number - 1
      @flight.status(selected) if selected.positive?
      return
    end

    File.open(File.join(@root, 'release.lock'), 'w', 0o600) do |lock|
      raise 'A beta release is already running on this Mac.' unless lock.flock(File::LOCK_EX | File::LOCK_NB)

      previous = JSON.parse(private_file('last-upload.json')) if File.exist?(@state)
      if action == 'beta-resume'
        raise 'No recorded upload to resume.' unless previous
        return resume(previous)
      end
      raise 'Unknown release command.' unless %w[beta beta-dry-run].include?(action)

      commit = git('rev-parse', '--verify', 'HEAD')
      dirty = git('status', '--porcelain', '--', 'App', 'AnalysisWidget', 'Watch', 'Ainsi.xcodeproj', 'Tests')
      raise 'Commit app, widget, project and test changes first. The release uses git HEAD.' unless dirty.empty?

      if action == 'beta' && previous && previous.fetch('commit') == commit
        puts 'Reusing the recorded upload for this commit.'
        return resume(previous)
      end

      version = version_at(commit)
      notes = File.read(ENV.fetch('NOTES', NOTES), encoding: 'UTF-8').strip
      raise 'Provide 1–4000 bytes of UTF-8 What to Test text.' unless notes.valid_encoding? && notes.bytesize.between?(1, 4000)
      raise 'Refusing private key material in release notes.' if notes.match?(/-----BEGIN .*PRIVATE KEY-----/)
      connect(version)
      number = @flight.next_number
      record = { 'commit' => commit, 'version' => version, 'number' => number, 'notes' => notes,
                 'app_id' => @config.fetch('app_id'), 'group_id' => @config.fetch('group_id') }
      puts "#{action} · #{commit[0, 10]} · #{version} (#{number}) · #{TestFlight::GROUP}"
      build(record, dry: action == 'beta-dry-run')
      return if action == 'beta-dry-run'

      distribute(record)
    end
  end

  private

  def private_file(name)
    path = File.join(@root, name)
    stat = File.lstat(path)
    raise "Use an owner-only file (chmod 600) for #{name}" unless stat.file? && stat.owned? && (stat.mode & 0o077).zero?
    File.binread(path)
  rescue Errno::ENOENT
    raise "Missing #{name} in #{@root}. See the TestFlight setup in README.md."
  end

  def git(*args)
    IO.popen(['git', *args], &:read).strip.tap { raise 'Git command failed.' unless $?.success? }
  end

  def version_at(commit)
    versions = git('show', "#{commit}:#{PROJECT}").scan(/MARKETING_VERSION = ([0-9.]+);/).flatten.uniq
    raise 'Expected one marketing version for Ainsi and the widget.' unless versions.one?
    versions.first
  end

  def connect(version)
    api = Spaceship::ConnectAPI
    id = @config.fetch('key_id')
    raise 'Unexpected key ID.' unless id.match?(/\A[A-Z0-9]{10}\z/)
    api.token = api::Token.create(key_id: id, issuer_id: @config.fetch('issuer_id'), key: private_file("AuthKey_#{id}.p8"))
    app = api::App.get(app_id: @config.fetch('app_id'), includes: nil)
    @flight = TestFlight.new(app: app, group_id: @config.fetch('group_id'), version: version, api: api)
  end

  def build(record, dry:)
    FileUtils.mkdir_p(@logs)
    log = Dir.mktmpdir("#{record.fetch('number')}-", @logs)
    puts "Logs: #{log}"
    # Bash can read the tail after a lengthy compile, while the checkout is being edited.
    script = File.join(log, 'beta-build.sh')
    FileUtils.cp(File.join(__dir__, 'beta-build.sh'), script)
    Dir.mktmpdir('AinsiBeta-', '/tmp') do |out|
      env = { 'DEVELOPMENT_TEAM' => @config.fetch('team_id') }
      args = record.values_at('number', 'commit', 'version').map(&:to_s)
      unless system(env, '/bin/bash', script, out, *args)
        raise "Archive or tests failed. See #{log}."
      end
      if dry
        puts 'Dry run passed. Nothing uploaded or distributed.'
        return
      end
      raise 'Build number taken during archive. Run make beta again.' unless @flight.next_number == record.fetch('number')
      puts 'Uploading the verified archive with Xcode…'
      upload_log = File.join(log, 'upload.log')
      ok = system('xcodebuild', '-exportArchive', '-allowProvisioningUpdates',
                  '-archivePath', File.join(out, 'Release.xcarchive'), '-exportPath', File.join(out, 'export'),
                  '-exportOptionsPlist', File.join(out, 'ExportOptions.plist'), out: upload_log, err: [:child, :out])
      raise "Upload not confirmed. Check #{upload_log} and make beta-status." unless ok

      File.write("#{@state}.tmp", JSON.generate(record), perm: 0o600)
      File.rename("#{@state}.tmp", @state)
      archives = File.join(@archives, Time.now.strftime('%Y-%m-%d'))
      FileUtils.mkdir_p(archives)
      FileUtils.mv(File.join(out, 'Release.xcarchive'), File.join(archives, "Ainsi #{args.first} #{Time.now.to_i}.xcarchive"))
    ensure
      Dir.glob(File.join(out, '*.log')).each { |file| FileUtils.mv(file, log) }
    end
  end

  def resume(record)
    unless %w[app_id group_id].all? { |field| record.fetch(field) == @config.fetch(field) }
      raise 'The recorded upload belongs to another app or group.'
    end
    connect(record.fetch('version'))
    distribute(record)
  end

  def distribute(record)
    puts 'Upload confirmed. If interrupted, continue with make beta-resume.'
    @flight.distribute(record.fetch('number'), record.fetch('notes'))
    puts "Testing · #{TestFlight::GROUP} · build #{record.fetch('number')}"
  end
end

if $PROGRAM_NAME == __FILE__
  File.umask(0o077)
  $stdout.sync = true
  begin
    BetaRelease.new.run(ARGV.fetch(0))
  rescue JSON::ParserError
    abort 'Invalid local TestFlight configuration or upload record.'
  rescue StandardError => e
    # Avoid printing HTTP request bodies, headers and private key material.
    abort "#{e.class}: #{e.message.lines.first.to_s.gsub(/[a-zA-Z0-9_.-]{65,}/, '[redacted]')[0, 300]}"
  end
end
