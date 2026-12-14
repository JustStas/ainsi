# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require_relative "beta"

class SimulatorCleanupTest < Minitest::Test
  ID = "00000000-0000-0000-0000-000000000001"

  def run_layout(id: ID, outcome: "pass")
    Dir.mktmpdir do |dir|
      # Stand in for Xcode and CoreSimulator. Never boot a real device in this suite.
      File.write("#{dir}/xcodebuild", <<~'SH')
        #!/bin/bash
        echo Booted > "$STATE"
        [[ "$*" == *build-for-testing* ]] && exit 0
        case "$OUTCOME" in
          fail) exit 1 ;;
          cancel) kill -TERM "$PPID" ;;
        esac
      SH
      File.write("#{dir}/xcrun", <<~'SH')
        #!/bin/bash
        case "$*" in
          "simctl list devices $UDID") echo "iPhone ($UDID) ($(cat "$STATE"))" ;;
          "simctl shutdown $UDID") echo Shutdown > "$STATE" ;;
          *) exit 2 ;;
        esac
      SH
      FileUtils.chmod(0o700, %w[xcodebuild xcrun].map { |tool| "#{dir}/#{tool}" })
      state = "#{dir}/state"
      File.write(state, "Shutdown")
      env = { "PATH" => "#{dir}:/usr/bin:/bin", "STATE" => state, "UDID" => ID,
              "AINSI_SIZES" => "L", "OUTCOME" => outcome }
      output, result = Open3.capture2e(env, "/bin/bash", File.join(__dir__, "check-layout.sh"), id, dir)
      assert_equal "Shutdown", File.read(state).strip, output
      result
    end
  end

  def test_stops_the_selected_simulator_after_layout_checks
    assert run_layout.success?
  end

  def test_stops_the_simulator_and_keeps_the_failure
    refute run_layout(outcome: "fail").success?
  end

  def test_stops_the_simulator_after_cancellation
    refute run_layout(outcome: "cancel").success?
  end

  def test_rejects_a_device_group_before_launching_xcode
    refute run_layout(id: "all").success?
  end
end

class TestFlightTest < Minitest::Test
  App = Struct.new(:id, :bundle_id, :get_beta_groups)
  Group = Struct.new(:id, :name, :is_internal_group, :fetch_builds, :public_link_enabled)
  Upload = Struct.new(:cf_build_version, :state)
  Response = Struct.new(:all_pages)
  Page = Struct.new(:to_models)
  Detail = Struct.new(:id, :external_build_state, :auto_notify_enabled)
  Localization = Struct.new(:id, :locale, :whats_new)
  Build = Struct.new(:id, :app_id, :bundle_id, :platform, :app_version, :version,
                     :processing_state, :expired, :build_beta_detail, :get_beta_build_localizations, :writes) do
    def post_beta_app_review_submission
      writes << :submit
    end

    def add_beta_groups(beta_groups:)
      writes << [:assign, beta_groups.map(&:id)]
      beta_groups.each { |group| group.fetch_builds << self }
    end
  end

  def setup
    @group = Group.new("external", "Ainsi Beta", false, [])
    @app = App.new("app", "local.ration.Ritm", [@group])
    @uploads, @builds, @polls, @writes = [], [], [], []
    @api = Module.new
    @api.const_set(:Build, @api)
    uploads, builds, polls, writes = @uploads, @builds, @polls, @writes
    @api.define_singleton_method(:get_build_uploads) do |app_id:, filter:, limit:|
      Response.new(uploads.map { |upload| Page.new([upload]) })
    end
    @api.define_singleton_method(:all) do |app_id:, version:, platform:, includes:, build_number: nil|
      raise "Wrong app or version" unless [app_id, version, platform] == ["app", "0.1", "IOS"]
      next builds if build_number.nil?

      raise "Wrong build" unless build_number == "101"
      [polls.size > 1 ? polls.shift : polls.first].compact
    end
    @api.define_singleton_method(:post_beta_build_localizations) do |build_id:, attributes:|
      writes << [:create, build_id, attributes]
    end
    @api.define_singleton_method(:patch_beta_build_localizations) do |localization_id:, attributes:|
      writes << [:edit, localization_id, attributes]
    end
    @api.define_singleton_method(:patch_build_beta_details) do |build_beta_details_id:, attributes:|
      writes << [:notify, build_beta_details_id, attributes]
    end
  end

  def client
    TestFlight.new(app: @app, group_id: "external", version: "0.1", api: @api)
  end

  def build(state, processing: "VALID", number: "101")
    Build.new("b#{number}", @app.id, @app.bundle_id, "IOS", "0.1", number,
              processing, false, Detail.new("detail", state, state != "READY_FOR_BETA_SUBMISSION"),
              [Localization.new("english", "en-GB", "Check goals")], @writes)
  end

  def distribute(timeout: 1)
    # Simulated release messages should never look like a real submission.
    capture_io { return client.distribute(101, "Check goals", timeout: timeout, interval: 0) }
  end

  def test_requires_exact_app_and_external_group
    @app.bundle_id = "other.app"
    assert_raises(RuntimeError) { client }
    @app.bundle_id = "local.ration.Ritm"
    @group.is_internal_group = true
    assert_raises(RuntimeError) { client }
    @group.is_internal_group = false
    @group.id = "another-id"
    assert_raises(RuntimeError) { client }
    @group.id, @group.name = "external", "another group"
    assert_raises(RuntimeError) { client }
    assert_empty @writes
  end

  def test_next_number_includes_all_upload_pages_and_processed_builds
    @uploads << Upload.new("99", { "state" => "COMPLETE" }) << Upload.new("100", { "state" => "PROCESSING" })
    @builds << build("IN_BETA_TESTING", number: "98")
    assert_equal 101, client.next_number
    @builds << build("IN_BETA_TESTING", number: "105")
    assert_equal 106, client.next_number
    assert_empty @writes
  end

  def test_waits_for_processing_submits_once_and_verifies_group
    ready = build("READY_FOR_BETA_SUBMISSION")
    ready.get_beta_build_localizations.clear
    @polls.push(nil, build("PROCESSING", processing: "PROCESSING"), ready,
                build("WAITING_FOR_BETA_REVIEW"), build("IN_BETA_REVIEW"), build("IN_BETA_TESTING"))
    assert distribute
    assert_includes @writes, [:create, "b101", { locale: "en-GB", whatsNew: "Check goals" }]
    assert_includes @writes, [:notify, "detail", { autoNotifyEnabled: true }]
    assert_equal 1, @writes.count(:submit)
    assert_equal 1, @writes.count([:assign, ["external"]])
    assert_equal 1, @polls.length
  end

  def test_resuming_testing_build_does_not_send_anything
    live = build("IN_BETA_TESTING")
    @group.fetch_builds << build("IN_BETA_TESTING", number: "100")
    @polls << live
    capture_io do
      refute client.status(101)
      @group.fetch_builds << live
      assert client.status(101)
    end
    assert distribute
    assert_empty @writes
  end

  def test_already_approved_build_updates_existing_notes_without_new_review
    approved = build("READY_FOR_BETA_TESTING")
    approved.get_beta_build_localizations.first.whats_new = "Old notes"
    @polls.push(approved, build("IN_BETA_TESTING"))
    assert distribute
    assert_includes @writes, [:edit, "english", { whatsNew: "Check goals" }]
    refute_includes @writes, :submit
  end

  def test_pending_review_is_not_success_and_is_not_resubmitted
    pending = build("WAITING_FOR_BETA_REVIEW")
    @group.fetch_builds << pending
    @polls << pending
    error = assert_raises(RuntimeError) { distribute(timeout: 0) }
    assert_match(/WAITING_FOR_BETA_REVIEW/, error.message)
    refute_includes @writes, :submit
  end

  def test_failed_upload_before_a_build_exists
    @uploads << Upload.new("101", { "state" => "FAILED" })
    error = assert_raises(RuntimeError) { distribute(timeout: 0) }
    assert_match(/FAILED/, error.message)
    assert_empty @writes
  end

  def test_approved_assigned_build_still_enables_notifications
    approved = build("READY_FOR_BETA_TESTING")
    approved.build_beta_detail.auto_notify_enabled = false
    @group.fetch_builds << approved
    @polls.push(approved, build("IN_BETA_TESTING"))
    assert distribute
    assert_equal [[:notify, "detail", { autoNotifyEnabled: true }]], @writes
  end

  def test_missing_build_is_not_reported_as_processing
    output, = capture_io { refute client.status(101) }
    assert_match(/NOT_FOUND/, output)
    assert_empty @writes
  end

  def test_rejected_or_failed_build_is_not_distributed
    [build("BETA_REJECTED"), build("PROCESSING_EXCEPTION", processing: "FAILED")].each do |bad|
      @polls.replace([bad])
      assert_raises(RuntimeError) { distribute }
      assert_empty @writes
    end
  end
end

# Exercise the command's real snapshot, export and resume decisions. Never use a
# real signing account, xcodebuild, TestFlight or the user's home in these tests.
class BetaReleaseTest < Minitest::Test
  class LocalRun < BetaRelease
    attr_accessor :numbers, :dirty, :fail_at
    attr_reader :deliveries, :exports, :archives_run

    def initialize(home:)
      super
      @numbers, @deliveries, @exports, @archives_run = [101, 101], [], [], []
    end


    def git(action, *)
      case action
      when "rev-parse" then "1" * 40
      when "status" then dirty ? "M App/Diary.swift" : ""
      when "show" then "MARKETING_VERSION = 0.1;"
      else raise action
      end
    end

    def connect(version)
      raise "Unexpected version" unless version == "0.1"
      @flight = self
    end

    def next_number
      numbers.shift || raise("Unexpected number lookup")
    end

    def distribute(*args)
      return super if args.one?
      deliveries << args
    end

    def system(*args, **redirects)
      if args.first.is_a?(Hash)
        @archives_run << args
        return false if fail_at == :archive
        Dir.mkdir(File.join(args[3], "Release.xcarchive"))
        File.write(File.join(args[3], "ExportOptions.plist"), "fixture")
        return true
      end
      raise "Unexpected command" unless args.take(2) == %w[xcodebuild -exportArchive]
      raise "Missing archive" unless File.directory?(args.fetch(args.index("-archivePath") + 1))
      raise "Missing plist" unless File.file?(args.fetch(args.index("-exportOptionsPlist") + 1))
      raise "Missing export path" unless args.include?("-exportPath")
      File.write(redirects.fetch(:out), "fixture")
      exports << args
      fail_at != :upload
    end
  end

  def setup
    @home = Dir.mktmpdir
    @root = File.join(@home, ".config/ainsi/testflight")
    FileUtils.mkdir_p(@root)
    File.write(File.join(@root, "config.json"), JSON.generate(team_id: "team", app_id: "app", group_id: "group"), perm: 0o600)
    @release = LocalRun.new(home: @home)
    @notes = ENV.delete("NOTES")
  end

  def teardown
    ENV["NOTES"] = @notes
    FileUtils.remove_entry(@home)
  end

  def execute(target = "beta")
    capture_io { @release.run(target) }
  end

  def test_dry_run_is_local
    execute("beta-dry-run")
    assert_equal 1, @release.archives_run.size
    assert_empty @release.exports
    assert_empty @release.deliveries
    refute File.exist?(File.join(@root, "last-upload.json"))
  end

  def test_resume_reuses_the_confirmed_upload_and_notes
    ENV["NOTES"] = File.join(@home, "custom.txt")
    File.write(ENV["NOTES"], "Try the new goal settings")
    execute
    File.unlink(ENV["NOTES"])
    execute("beta-resume")
    execute
    assert_equal 1, @release.archives_run.size
    assert_equal 1, @release.exports.size
    assert_equal [[101, "Try the new goal settings"]] * 3, @release.deliveries
    @release.dirty = true
    assert_raises(RuntimeError) { execute }
    assert_equal 3, @release.deliveries.size
  end

  def test_collision_during_archive_cannot_reuse_someone_elses_build
    @release.numbers = [101, 102]
    assert_raises(RuntimeError) { execute }
    assert_empty @release.exports
    assert_empty @release.deliveries
  end

  def test_archiving_failure_prevents_an_upload
    @release.fail_at = :archive
    assert_raises(RuntimeError) { execute }
    assert_empty @release.exports
    assert_empty @release.deliveries
  end

  def test_parallel_release_is_blocked
    File.open(File.join(@root, "release.lock"), "w") do |file|
      file.flock(File::LOCK_EX)
      assert_raises(RuntimeError) { execute }
      assert_empty @release.archives_run
    end
  end

  def test_unconfirmed_upload_is_never_distributed
    @release.fail_at = :upload
    assert_raises(RuntimeError) { execute }
    assert_raises(RuntimeError) { execute("beta-resume") }
    assert_empty @release.deliveries
  end
end
