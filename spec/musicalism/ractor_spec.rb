# frozen_string_literal: true

require 'spec_helper'

Warning[:experimental] = false

RSpec.describe 'Ractor safety' do
  def in_ractor(*args, &block)
    Ractor.new(*args, &block).value
  end

  def constants_under(namespace)
    namespace.constants.flat_map do |name|
      value = namespace.const_get(name)
      nested = value.is_a?(Module) && value.name.start_with?('Musicalism') ? constants_under(value) : []
      [["#{namespace}::#{name}", value]] + nested
    end
  end

  it 'makes every constant shareable' do
    non_shareable = constants_under(Musicalism).reject { |_, value| Ractor.shareable?(value) }.map(&:first)
    expect(non_shareable).to be_empty
  end

  describe 'value objects' do
    it 'builds notes that can be shared without copying' do
      expect(Ractor.shareable?(Musicalism::Note.new('C#4'))).to be true
    end

    it 'builds keys that can be shared without copying' do
      expect(Ractor.shareable?(Musicalism::Key['A minor'])).to be true
    end

    it 'passes a key into a Ractor by reference' do
      key = Musicalism::Key.major('G')
      expect(in_ractor(key, &:object_id)).to eq(key.object_id)
      expect(in_ractor(key) { |shared| shared.chord(:V).to_s }).to eq('D major')
    end
  end

  describe 'inside a Ractor' do
    it 'parses, transposes and counts notes' do
      result = in_ractor do
        note = Musicalism::Note.new('Bb', 3)
        [note.to_midi, note.transpose(2).map(&:pitch), Musicalism::Note.from_midi(61).pitch]
      end
      expect(result).to eq([58, %w[B# C Dbb], 'C#'])
    end

    it 'raises the gem errors' do
      expect(in_ractor { Musicalism::Note.new('H4') rescue $!.class }).to eq(Musicalism::Note::UnkownNoteError)
    end

    it 'builds scales and keys' do
      result = in_ractor do
        key = Musicalism::Key['E major']
        [key.signature, key.numerals, key.relative.to_s, Musicalism::MelodicMinorScale.new('A').notes.map(&:pitch)]
      end
      expect(result).to eq([%w[F# C# G# D#], %i[I ii iii IV V vi vii], 'C# minor', %w[A B C D E F# G#]])
    end

    it 'builds chords by numeral and harmonic function' do
      result = in_ractor do
        key = Musicalism::Key.minor('A')
        [key.chord(:V, inversion: 1).to_midi, key.chords(:subdominant).map(&:to_s)]
      end
      expect(result).to eq([[80, 83, 88], ['D minor', 'B diminished', 'F major']])
    end

    it 'modulates with voice leading' do
      chords = in_ractor { Musicalism::Key['C major'].modulate_to('G major', via: :vi).map(&:to_midi) }
      expect(chords).to eq([[60, 64, 67], [60, 64, 69], [62, 66, 69], [62, 67, 71]])
    end

    it 'repeats a seeded random modulation' do
      on_main = Musicalism::Key['C major'].modulate_to('A minor', random: Random.new(7)).map(&:to_midi)
      expect(in_ractor { Musicalism::Key['C major'].modulate_to('A minor', random: Random.new(7)).map(&:to_midi) })
        .to eq(on_main)
    end

    it 'voice-leads a progression' do
      result = in_ractor do
        key = Musicalism::Key.major('F')
        Musicalism::Chord.voice_lead(%i[I IV V I].map { |numeral| key.chord(numeral) }).map(&:to_midi)
      end
      expect(result).to eq(Musicalism::Chord.voice_lead(%i[I IV V I].map { |n| Musicalism::Key.major('F').chord(n) })
                                            .map(&:to_midi))
    end

    it 'walks the key graph' do
      result = in_ractor do
        key = Musicalism::Key['C major']
        path = key.path_to('F# major', random: Random.new(3))
        [key.distance_to('F# major'), key.farthest_distance, path.size, key.modulate_through(path).size,
         key.closely_related.map(&:to_s), key.pivot_chords('G major').map(&:to_s).first]
      end
      expect(result).to eq([6, 7, 7, 19, ['G major', 'F major', 'A minor'], 'A minor: vi in C major = ii in G major'])
    end

    it 'tonicizes degrees' do
      result = in_ractor do
        key = Musicalism::Key['C major']
        [key.tonicize(:ii).to_s, key.secondary_dominant(:V).to_s, key.two_five(:vi).map(&:to_s)]
      end
      expect(result).to eq(['D minor', 'D major', ['B diminished', 'E major']])
    end
  end

  it 'serves requests from a pool of worker Ractors' do
    keys = %w[C G D A E B].map { |tonic| Musicalism::Key.major(tonic) }
    workers = keys.map do |key|
      Ractor.new(key) { |shared| shared.modulate_to(shared.dominant_key, via: :vi).map(&:to_s) }
    end
    expect(workers.map(&:value)).to eq(keys.map { |key| key.modulate_to(key.dominant_key, via: :vi).map(&:to_s) })
  end
end
