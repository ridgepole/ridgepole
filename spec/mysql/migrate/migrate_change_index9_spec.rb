# frozen_string_literal: true

describe 'Ridgepole::Client#diff -> migrate', condition: :mysql80 do
  let(:dsl) do
    <<-RUBY
      create_table "employees", force: :cascade do |t|
        t.string "first_name", limit: 14
        t.string "last_name", limit: 16
        t.index #{index}
      end
    RUBY
  end

  before { subject.diff(dsl).migrate }
  subject { client }

  [
    '["first_name"], name: "idx", order: :desc',
    '["first_name"], name: "idx", order: { first_name: :desc }',
    '["first_name"], name: "idx", order: { "first_name" => :desc }',
    '["first_name"], name: "idx", order: { first_name: :asc }',
    '["first_name", "last_name"], name: "idx", order: :desc',
    '["first_name", "last_name"], name: "idx", order: { first_name: :desc, last_name: :desc }',
    '["first_name", "last_name"], name: "idx", order: { first_name: :desc, last_name: :asc }'
  ].each do |definition|
    context "when index is not changed (#{definition})" do
      let(:index) { definition }

      it { expect(subject.diff(dsl).differ?).to be_falsy }
    end
  end

  context 'when order is changed' do
    let(:index) { '["first_name", "last_name"], name: "idx", order: { first_name: :desc }' }

    it {
      delta = subject.diff(dsl.sub('{ first_name: :desc }', '{ last_name: :desc }'))
      expect(delta.differ?).to be_truthy
      delta.migrate
      expect(subject.dump).to include 'order: { last_name: :desc }'
    }
  end
end
