# frozen_string_literal: true

describe 'Ridgepole::Client#diff -> migrate', condition: %i[mysql57 mysql80] do
  [false, true].each do |bulk_change|
    context "when rename columns of index that has the conventional name (bulk_change: #{bulk_change})" do
      let(:actual_dsl) do
        <<-RUBY
          create_table "employees", force: :cascade do |t|
            t.string "first_name"
            t.string "last_name"
            t.index ["first_name", "last_name"], name: "index_employees_on_first_name_and_last_name"
            t.index ["first_name"], name: "index_employees_on_first_name"
            t.index ["last_name"], name: "idx"
          end
        RUBY
      end

      let(:renamed_dsl) do
        <<-RUBY
          create_table "employees", force: :cascade do |t|
            t.string "first_name2", renamed_from: "first_name"
            t.string "last_name2", renamed_from: "last_name"
            t.index ["first_name2", "last_name2"], #{both_name}
            t.index ["first_name2"], #{first_name}
            t.index ["last_name2"], name: "idx"
          end
        RUBY
      end

      before { subject.diff(actual_dsl).migrate }
      subject { client(bulk_change: bulk_change) }

      context 'when index names are not changed' do
        let(:both_name) { 'name: "index_employees_on_first_name_and_last_name"' }
        let(:first_name) { 'name: "index_employees_on_first_name"' }

        it {
          delta = subject.diff(renamed_dsl)
          expect(delta.script).not_to match(/index/)
          expect(delta.migrate(noop: true).last).not_to match(/index/i)
          delta.migrate
          expect(subject.dump).to include both_name, first_name, 'name: "idx"'
          expect(subject.diff(renamed_dsl).differ?).to be_falsy
        }

        it 'does not need a connection to compare' do
          allow(Ridgepole::ConnectionAdapters).to receive_messages(mysql?: false, postgresql?: false)
          allow(ActiveRecord::Base).to receive(:connection).and_raise(ActiveRecord::ConnectionNotEstablished)
          delta = Ridgepole::Client.diff(actual_dsl, renamed_dsl, bulk_change: bulk_change)
          expect(delta.script).not_to match(/index/)
        end
      end

      context 'when index names are omitted' do
        let(:both_name) { 'unique: false' }
        let(:first_name) { 'unique: false' }

        it {
          delta = subject.diff(renamed_dsl)
          expect(delta.script).not_to match(/remove_index|add_index|t\.index/)
          expect(delta.migrate(noop: true).last.scan(/index_employees_on_\w+/)).to eq %w[
            index_employees_on_first_name_and_last_name index_employees_on_first_name2_and_last_name2
            index_employees_on_first_name index_employees_on_first_name2
          ]
          delta.migrate
          expect(subject.dump).to include(
            'name: "index_employees_on_first_name2_and_last_name2"', 'name: "index_employees_on_first_name2"', 'name: "idx"'
          )
          expect(subject.diff(renamed_dsl).differ?).to be_falsy
        }
      end
    end

    context "when both definitions omit the index name (bulk_change: #{bulk_change})" do
      let(:actual_dsl) { <<-RUBY }
        create_table "employees", force: :cascade do |t|
          t.string "first_name"
          t.index ["first_name"]
        end
      RUBY

      let(:renamed_dsl) { <<-RUBY }
        create_table "employees", force: :cascade do |t|
          t.string "first_name2", renamed_from: "first_name"
          t.index ["first_name2"]
        end
      RUBY

      before { subject.diff(actual_dsl).migrate }
      subject { client(bulk_change: bulk_change) }

      it {
        Ridgepole::Client.diff(actual_dsl, renamed_dsl, bulk_change: bulk_change).migrate
        expect(subject.dump).to include 'name: "index_employees_on_first_name2"'
      }
    end

    context "when the new conventional name is already used (bulk_change: #{bulk_change})" do
      let(:actual_dsl) { <<-RUBY }
        create_table "employees", force: :cascade do |t|
          t.string "first_name"
          t.string "last_name"
          t.index ["first_name"]
          t.index ["last_name"], name: "index_employees_on_first_name2"
        end
      RUBY

      let(:last_name_options) { ', name: "index_employees_on_first_name2"' }

      let(:renamed_dsl) { <<-RUBY }
        create_table "employees", force: :cascade do |t|
          t.string "first_name2", renamed_from: "first_name"
          t.string "last_name"
          t.index ["first_name2"]
          t.index ["last_name"]#{last_name_options}
        end
      RUBY

      before { subject.diff(actual_dsl).migrate }
      subject { client(bulk_change: bulk_change) }

      it 'keeps the current names' do
        subject.diff(renamed_dsl).migrate
        expect(subject.dump).to include(
          '["first_name2"], name: "index_employees_on_first_name"', '["last_name"], name: "index_employees_on_first_name2"'
        )
        expect(subject.diff(renamed_dsl).differ?).to be_falsy
      end

      context 'when the index using the name has no name in the definition' do
        let(:last_name_options) { '' }

        it 'keeps the current names' do
          subject.diff(renamed_dsl).migrate
          expect(subject.dump).to include(
            '["first_name2"], name: "index_employees_on_first_name"', '["last_name"], name: "index_employees_on_first_name2"'
          )
          expect(subject.diff(renamed_dsl).differ?).to be_falsy
        end
      end
    end

    context "when another column of the index is dropped (bulk_change: #{bulk_change})" do
      let(:actual_dsl) { <<-RUBY }
        create_table "employees", force: :cascade do |t|
          t.string "first_name"
          t.string "last_name"
          t.index ["first_name", "last_name"]
        end
      RUBY

      let(:renamed_dsl) { <<-RUBY }
        create_table "employees", force: :cascade do |t|
          t.string "first_name2", renamed_from: "first_name"
          t.index ["first_name2"]
        end
      RUBY

      before { subject.diff(actual_dsl).migrate }
      subject { client(bulk_change: bulk_change) }

      it 'keeps the current name' do
        subject.diff(renamed_dsl).migrate
        expect(subject.dump).to include '["first_name2"], name: "index_employees_on_first_name_and_last_name"'
        expect(subject.diff(renamed_dsl).differ?).to be_falsy
      end

      it 'keeps the current name if both definitions omit the index name' do
        Ridgepole::Client.diff(actual_dsl, renamed_dsl, bulk_change: bulk_change).migrate
        expect(subject.dump).to include '["first_name2"], name: "index_employees_on_first_name_and_last_name"'
        expect(subject.diff(renamed_dsl).differ?).to be_falsy
      end
    end
  end
end
