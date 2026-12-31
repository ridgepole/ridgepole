# frozen_string_literal: true

describe 'Ridgepole::Client#diff -> migrate' do
  context 'when change column (add collation)' do
    let(:actual_dsl) do
      erbh(<<-ERB)
        create_table "employee_clubs", id: { type: :bigint, unsigned: true }, force: :cascade do |t|
          t.integer "club_id", null: false, unsigned: true
          t.integer "emp_no", null: false
          t.string  "string", null: false, collation: "ascii_bin"
          t.text    "text", null: false
        end
      ERB
    end

    let(:expected_dsl) do
      erbh(<<-ERB)
        create_table "employee_clubs", id: { type: :bigint, unsigned: true }, force: :cascade do |t|
          t.integer "club_id", null: false, unsigned: true
          t.integer "emp_no", null: false
          t.string  "string", null: false, collation: "ascii_bin"
          t.text    "text", null: false, collation: "utf8mb4_bin"
        end
      ERB
    end

    before { subject.diff(actual_dsl).migrate }
    subject { client }

    specify do
      delta = subject.diff(expected_dsl)
      expect(delta.differ?).to be_truthy
      expect(subject.dump).to match_ruby actual_dsl
      delta.migrate
      expect(subject.dump).to match_ruby expected_dsl
    end
  end

  context 'when change column (delete collation)' do
    let(:actual_dsl) do
      erbh(<<-ERB)
        create_table "employee_clubs", id: { type: :bigint, unsigned: true }, force: :cascade do |t|
          t.integer "club_id", null: false, unsigned: true
          t.integer "emp_no", null: false
          t.string  "string", null: false, collation: "ascii_bin"
          t.text    "text", null: false, collation: "utf8mb4_bin"
        end
      ERB
    end

    let(:expected_dsl) do
      erbh(<<-ERB)
        create_table "employee_clubs", id: { type: :bigint, unsigned: true }, force: :cascade do |t|
          t.integer "club_id", null: false, unsigned: true
          t.integer "emp_no", null: false
          t.string  "string", null: false, collation: "ascii_bin"
          t.text    "text", null: false, collation: <%= i cond(">= 7.1", ":no_collation", 'nil') %>
        end
      ERB
    end

    before { subject.diff(actual_dsl).migrate }
    subject { client }

    specify do
      delta = subject.diff(expected_dsl)
      expect(delta.differ?).to be_truthy
      expect(subject.dump).to match_ruby actual_dsl
      delta.migrate

      if ActiveRecord.gem_version < Gem::Version.new('7.1.0')
        expect(subject.dump).to match_ruby expected_dsl.gsub(', collation: nil', '') # for AR 7.0.4
      else
        expect(subject.dump).to match_ruby expected_dsl.gsub(', collation: :no_collation', '') # for AR 7.1.0
      end
    end
  end

  context 'when change column (omit collation)' do
    let(:actual_dsl) do
      erbh(<<-ERB)
        create_table "employee_clubs", id: { type: :bigint, unsigned: true }, force: :cascade do |t|
          t.integer "club_id", null: false, unsigned: true
          t.integer "emp_no", null: false
          t.string  "string", null: false, collation: "ascii_bin"
          t.text    "text", null: false, collation: "utf8mb4_bin"
        end
      ERB
    end

    let(:expected_dsl) do
      erbh(<<-ERB)
        create_table "employee_clubs", id: { type: :bigint, unsigned: true }, force: :cascade do |t|
          t.integer "club_id", null: false, unsigned: true
          t.integer "emp_no", null: false
          t.string  "string", null: false
          t.text    "text", null: false
        end
      ERB
    end

    before { subject.diff(actual_dsl).migrate }
    subject { client }

    specify do
      delta = subject.diff(expected_dsl)
      expect(delta.differ?).to be_truthy
      expect(subject.dump).to match_ruby actual_dsl
      delta.migrate
      expect(subject.dump).to match_ruby expected_dsl
      expect(subject.diff(expected_dsl).differ?).to be_falsey
    end
  end

  context 'when change column (omit collation and change the table collation)' do
    let(:actual_dsl) do
      erbh(<<-ERB)
        create_table "employee_clubs", force: :cascade, charset: "utf8mb4", collation: "utf8mb4_unicode_ci" do |t|
          t.string "string", null: false, collation: "utf8mb4_bin"
          t.text   "text", null: false, collation: "utf8mb4_bin"
        end
      ERB
    end

    let(:expected_dsl) do
      erbh(<<-ERB)
        create_table "employee_clubs", force: :cascade, charset: "utf8mb4", collation: "utf8mb4_bin" do |t|
          t.string "string", null: false
          t.text   "text", null: false
        end
      ERB
    end

    before { subject.diff(actual_dsl).migrate }
    subject { client(dump_without_table_options: false, mysql_change_table_options: true) }

    specify do
      delta = subject.diff(expected_dsl)
      expect(delta.differ?).to be_truthy
      expect(subject.dump).to match_ruby actual_dsl
      delta.migrate
      expect(subject.dump).to match_ruby expected_dsl
    end
  end

  context 'when change column (change collation)' do
    let(:actual_dsl) do
      erbh(<<-ERB)
        create_table "employee_clubs", id: { type: :bigint, unsigned: true }, force: :cascade do |t|
          t.integer "club_id", null: false, unsigned: true
          t.integer "emp_no", null: false
          t.string  "string", null: false, collation: "ascii_bin"
          t.text    "text", null: false, collation: "utf8mb4_bin"
        end
      ERB
    end

    let(:expected_dsl) do
      erbh(<<-ERB)
        create_table "employee_clubs", id: { type: :bigint, unsigned: true }, force: :cascade do |t|
          t.integer "club_id", null: false, unsigned: true
          t.integer "emp_no", null: false
          t.string  "string", null: false, collation: "utf8mb4_bin"
          t.text    "text", null: false, collation: "ascii_bin"
        end
      ERB
    end

    before { subject.diff(actual_dsl).migrate }
    subject { client }

    specify do
      delta = subject.diff(expected_dsl)
      expect(delta.differ?).to be_truthy
      expect(subject.dump).to match_ruby actual_dsl
      delta.migrate
      expect(subject.dump).to match_ruby expected_dsl
    end
  end

  context 'when change column (no change collation)' do
    let(:actual_dsl) do
      erbh(<<-ERB)
        create_table "employee_clubs", id: { type: :bigint, unsigned: true }, force: :cascade do |t|
          t.integer "club_id", null: false, unsigned: true
          t.integer "emp_no", null: false
          t.string  "string", null: false, collation: "ascii_bin"
          t.text    "text", null: false, collation: "utf8mb4_bin"
        end
      ERB
    end

    before { subject.diff(actual_dsl).migrate }
    subject { client }

    specify do
      delta = subject.diff(actual_dsl)
      expect(delta.differ?).to be_falsey
      expect(subject.dump).to match_ruby actual_dsl
      delta.migrate
      expect(subject.dump).to match_ruby actual_dsl
    end

    describe '#diff' do
      specify do
        Tempfile.open("#{File.basename __FILE__}.#{$PROCESS_ID}") do |f|
          f.puts(actual_dsl)
          f.flush

          opts = ['--dump-without-table-options']
          out, status = run_ridgepole('--diff', "'#{JSON.dump(conn_spec)}'", f.path, *opts)
          expect(out).to be_empty
          expect(status.success?).to be_truthy
        end
      end
    end
  end
end
