// Built-in voice presets. Each one is just a set of engine parameters, so every preset can be
// opened in Voice Studio, changed, and saved as your own.
export const BUILTIN_PRESETS = [
  { id: 'natural', name: 'Natural', icon: '🙂', color: '#64748b', desc: 'Your own voice, cleaned up.', v: { compression: 0.35, clarity: 0.2 } },
  { id: 'deep', name: 'Deep', icon: '🐻', color: '#7c3aed', desc: 'Low, heavy and calm.', v: { pitch: -5, formant: -3, bass: 4, compression: 0.4 } },
  { id: 'high', name: 'High-pitched', icon: '🎈', color: '#ec4899', desc: 'Light and squeaky.', v: { pitch: 6, formant: 3, bass: -3 } },
  { id: 'robot', name: 'Robot', icon: '🤖', color: '#06b6d4', desc: 'Metallic machine voice.', v: { ring: 0.85, ringFreq: 55, flanger: 0.35, compression: 0.5, clarity: 0.3 } },
  { id: 'alien', name: 'Alien', icon: '👽', color: '#22c55e', desc: 'Wobbly voice from far away.', v: { pitch: 3, ring: 0.45, ringFreq: 330, flanger: 0.6, reverb: 0.25, reverbSize: 1.6 } },
  { id: 'monster', name: 'Monster', icon: '👹', color: '#b91c1c', desc: 'Huge, growling and scary.', v: { pitch: -9, formant: -6, distortion: 0.35, bass: 6, reverb: 0.2, reverbSize: 1.2, compression: 0.6 } },
  { id: 'radio', name: 'Radio', icon: '📻', color: '#d97706', desc: 'AM radio host.', v: { lowCut: 500, highCut: 4200, distortion: 0.15, compression: 0.8, clarity: 0.5 } },
  { id: 'telephone', name: 'Telephone', icon: '☎️', color: '#a16207', desc: 'Old phone line.', v: { lowCut: 400, highCut: 3200, compression: 0.7, distortion: 0.06 } },
  { id: 'echo', name: 'Echo', icon: '🏔️', color: '#0ea5e9', desc: 'Repeats across a valley.', v: { echo: 0.6, delay: 0.32, feedback: 0.45 } },
  { id: 'hall', name: 'Reverb hall', icon: '🏛️', color: '#6366f1', desc: 'Big concert hall.', v: { reverb: 0.6, reverbSize: 3.2 } },
  { id: 'distorted', name: 'Distorted', icon: '⚡', color: '#f97316', desc: 'Overdriven and gritty.', v: { distortion: 0.7, compression: 0.5, lowCut: 120 } },
  { id: 'cartoon', name: 'Cartoon', icon: '🐭', color: '#f43f5e', desc: 'Bouncy animated character.', v: { pitch: 4, formant: 5, chorus: 0.3, clarity: 0.4 } },
  { id: 'chipmunk', name: 'Chipmunk', icon: '🐿️', color: '#eab308', desc: 'Very high and fast-sounding.', v: { pitch: 11, formant: 6, bass: -6 } },
  { id: 'underwater', name: 'Underwater', icon: '🌊', color: '#0284c7', desc: 'Muffled and bubbling.', v: { highCut: 900, chorus: 1, flanger: 0.4, reverb: 0.3, reverbSize: 1.5 } },
  { id: 'narrator', name: 'Narrator', icon: '🎙️', color: '#475569', desc: 'Warm trailer voice.', v: { pitch: -2, formant: -1, bass: 5, clarity: 0.5, compression: 0.75, reverb: 0.1, reverbSize: 1 } },
  { id: 'synthetic', name: 'Synthetic', icon: '🧬', color: '#14b8a6', desc: 'Digital assistant tone.', v: { crush: 0.2, ring: 0.2, ringFreq: 140, chorus: 0.4, compression: 0.6 } },
  { id: 'retro', name: 'Retro 8-bit', icon: '🕹️', color: '#8b5cf6', desc: 'Old game console voice.', v: { pitch: 2, crush: 0.6, highCut: 6000 } },
  { id: 'megaphone', name: 'Megaphone', icon: '📢', color: '#dc2626', desc: 'Loud announcement horn.', v: { lowCut: 700, highCut: 3800, distortion: 0.45, compression: 0.85, volume: 0.9 } },
  { id: 'whisper', name: 'Whisper', icon: '🤫', color: '#94a3b8', desc: 'Breathy, secretive whisper.', v: { whisper: 0.9, lowCut: 300, treble: 4, compression: 0.6 } },
  { id: 'cave', name: 'Cave', icon: '🦇', color: '#57534e', desc: 'Deep cave with long echoes.', v: { reverb: 0.75, reverbSize: 5, echo: 0.35, delay: 0.45, feedback: 0.4, bass: 2 } },
];
