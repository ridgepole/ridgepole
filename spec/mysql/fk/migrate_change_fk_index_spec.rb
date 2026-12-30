# frozen_string_literal: true

describe 'Ridgepole::Client#diff -> migrate' do
  def child_dsl(*lines)
    erbh(<<-ERB)
      create_table "child", force: :cascade do |t|
        t.bigint "parent_id", null: false
        #{lines.join("\n        ")}
      end

      create_table "parent", force: :cascade do |t|
      end

      add_foreign_key "child", "parent"
    ERB
  end

  before { subject.diff(actual_dsl).migrate }
  subject { client }

  shared_examples 'replace the index in a single ALTER TABLE' do
    it {
      subject.diff(expected_dsl).migrate
      expect(subject.dump).to match_ruby expected_dsl
      expect(subject.diff(expected_dsl).differ?).to be_falsey
    }

    it {
      delta = subject.diff(expected_dsl)
      expect(delta.script).to start_with('change_table("child", bulk: true) do |t|')
      expect(delta.script).to eq client(bulk_change: true).diff(expected_dsl).script
    }
  end

  context 'when the only index of a foreign key becomes unique' do
    let(:actual_dsl) { child_dsl('t.index ["parent_id"], name: "index_child_on_parent_id"') }
    let(:expected_dsl) { child_dsl('t.index ["parent_id"], name: "index_child_on_parent_id", unique: true') }

    it_behaves_like 'replace the index in a single ALTER TABLE'
  end

  context 'when the only index of a foreign key gets another name' do
    let(:actual_dsl) { child_dsl('t.index ["parent_id"], name: "par_id"') }
    let(:expected_dsl) { child_dsl('t.index ["parent_id"], name: "index_child_on_parent_id"') }

    it_behaves_like 'replace the index in a single ALTER TABLE'
  end

  context 'when a new column is added to the only index of a foreign key' do
    let(:actual_dsl) { child_dsl('t.index ["parent_id"], name: "par_id"') }
    let(:expected_dsl) { child_dsl('t.integer "position"', 't.index ["parent_id", "position"], name: "par_id"') }

    it_behaves_like 'replace the index in a single ALTER TABLE'
  end

  context 'when a column of the only index of a foreign key is dropped' do
    let(:actual_dsl) { child_dsl('t.integer "position"', 't.index ["parent_id", "position"], name: "par_id_and_position", unique: true') }
    let(:expected_dsl) { child_dsl('t.index ["parent_id"], name: "par_id"') }

    before do
      ActiveRecord::Base.connection.execute('INSERT INTO parent (id) VALUES (1)')
      ActiveRecord::Base.connection.execute('INSERT INTO child (parent_id, position) VALUES (1, 1), (1, 2)')
    end

    it_behaves_like 'replace the index in a single ALTER TABLE'
  end

  context 'when the foreign key has another index' do
    let(:actual_dsl) { child_dsl('t.integer "position"', 't.index ["parent_id", "position"], name: "par_id_and_position"', 't.index ["parent_id"], name: "par_id"') }
    let(:expected_dsl) { child_dsl('t.integer "position"', 't.index ["parent_id", "position"], name: "par_id_and_position"', 't.index ["parent_id"], name: "par_id", unique: true') }

    it {
      delta = subject.diff(expected_dsl)
      expect(delta.script).to match_fuzzy erbh(<<-ERB)
        remove_index("child", name: "par_id")
        add_index("child", ["parent_id"], **<%= { name: "par_id", unique: true, using: :btree }.inspect %>)
      ERB
      delta.migrate
      expect(subject.dump).to match_ruby expected_dsl
    }
  end

  context 'when the foreign key is dropped, too' do
    let(:actual_dsl) { child_dsl('t.index ["parent_id"], name: "par_id"') }
    let(:expected_dsl) { child_dsl('t.index ["parent_id"], name: "par_id", unique: true').sub(/^\s*add_foreign_key.*$/, '') }

    it {
      delta = subject.diff(expected_dsl)
      expect(delta.script).to_not include('bulk: true')
      delta.migrate
      expect(subject.dump).to match_ruby expected_dsl
    }
  end
end
