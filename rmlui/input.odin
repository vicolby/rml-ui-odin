package rmlui

import "core:c"

// Rml::Input::KeyIdentifier. Values match RmlUi 6.3.
Key_Identifier :: enum c.int {
	Unknown = 0,
	Space = 1,
	Digit_0 = 2,
	Digit_1 = 3,
	Digit_2 = 4,
	Digit_3 = 5,
	Digit_4 = 6,
	Digit_5 = 7,
	Digit_6 = 8,
	Digit_7 = 9,
	Digit_8 = 10,
	Digit_9 = 11,
	A = 12,
	B = 13,
	C = 14,
	D = 15,
	E = 16,
	F = 17,
	G = 18,
	H = 19,
	I = 20,
	J = 21,
	K = 22,
	L = 23,
	M = 24,
	N = 25,
	O = 26,
	P = 27,
	Q = 28,
	R = 29,
	S = 30,
	T = 31,
	U = 32,
	V = 33,
	W = 34,
	X = 35,
	Y = 36,
	Z = 37,
	Oem_1 = 38, // US standard keyboard; the ';:' key.
	Oem_Plus = 39, // Any region; the '=+' key.
	Oem_Comma = 40, // Any region; the ',<' key.
	Oem_Minus = 41, // Any region; the '-_' key.
	Oem_Period = 42, // Any region; the '.>' key.
	Oem_2 = 43, // Any region; the '/?' key.
	Oem_3 = 44, // Any region; the '`~' key.
	Oem_4 = 45, // US standard keyboard; the '[{' key.
	Oem_5 = 46, // US standard keyboard; the '\|' key.
	Oem_6 = 47, // US standard keyboard; the ']}' key.
	Oem_7 = 48, // US standard keyboard; the ''"' key.
	Oem_8 = 49,
	Oem_102 = 50, // RT 102-key keyboard; the '<>' or '\|' key.
	Numpad_0 = 51,
	Numpad_1 = 52,
	Numpad_2 = 53,
	Numpad_3 = 54,
	Numpad_4 = 55,
	Numpad_5 = 56,
	Numpad_6 = 57,
	Numpad_7 = 58,
	Numpad_8 = 59,
	Numpad_9 = 60,
	Numpad_Enter = 61,
	Multiply = 62, // Asterisk on the numeric keypad.
	Add = 63, // Plus on the numeric keypad.
	Separator = 64,
	Subtract = 65, // Minus on the numeric keypad.
	Decimal = 66, // Period on the numeric keypad.
	Divide = 67, // Forward Slash on the numeric keypad.
	Oem_Nec_Equal = 68, // Equals key on the numeric keypad.
	Back = 69, // Backspace key.
	Tab = 70, // Tab key.
	Clear = 71,
	Return = 72,
	Pause = 73,
	Capital = 74, // Capslock key.
	Kana = 75, // IME Kana mode.
	Hangul = 76, // IME Hangul mode.
	Junja = 77, // IME Junja mode.
	Final = 78, // IME final mode.
	Hanja = 79, // IME Hanja mode.
	Kanji = 80, // IME Kanji mode.
	Escape = 81, // Escape key.
	Convert = 82, // IME convert.
	Nonconvert = 83, // IME nonconvert.
	Accept = 84, // IME accept.
	Modechange = 85, // IME mode change request.
	Prior = 86, // Page Up key.
	Next = 87, // Page Down key.
	End = 88,
	Home = 89,
	Left = 90, // Left Arrow key.
	Up = 91, // Up Arrow key.
	Right = 92, // Right Arrow key.
	Down = 93, // Down Arrow key.
	Select = 94,
	Print = 95,
	Execute = 96,
	Snapshot = 97, // Print Screen key.
	Insert = 98,
	Delete = 99,
	Help = 100,
	Left_Win = 101, // Left Windows key.
	Right_Win = 102, // Right Windows key.
	Apps = 103, // Applications key.
	Power = 104,
	Sleep = 105,
	Wake = 106,
	F1 = 107,
	F2 = 108,
	F3 = 109,
	F4 = 110,
	F5 = 111,
	F6 = 112,
	F7 = 113,
	F8 = 114,
	F9 = 115,
	F10 = 116,
	F11 = 117,
	F12 = 118,
	F13 = 119,
	F14 = 120,
	F15 = 121,
	F16 = 122,
	F17 = 123,
	F18 = 124,
	F19 = 125,
	F20 = 126,
	F21 = 127,
	F22 = 128,
	F23 = 129,
	F24 = 130,
	Numlock = 131, // Numlock key.
	Scroll = 132, // Scroll Lock key.
	Oem_Fj_Jisho = 133, // 'Dictionary' key.
	Oem_Fj_Masshou = 134, // 'Unregister word' key.
	Oem_Fj_Touroku = 135, // 'Register word' key.
	Oem_Fj_Loya = 136, // 'Left OYAYUBI' key.
	Oem_Fj_Roya = 137, // 'Right OYAYUBI' key.
	Left_Shift = 138,
	Right_Shift = 139,
	Left_Control = 140,
	Right_Control = 141,
	Left_Menu = 142,
	Right_Menu = 143,
	Browser_Back = 144,
	Browser_Forward = 145,
	Browser_Refresh = 146,
	Browser_Stop = 147,
	Browser_Search = 148,
	Browser_Favorites = 149,
	Browser_Home = 150,
	Volume_Mute = 151,
	Volume_Down = 152,
	Volume_Up = 153,
	Media_Next_Track = 154,
	Media_Prev_Track = 155,
	Media_Stop = 156,
	Media_Play_Pause = 157,
	Launch_Mail = 158,
	Launch_Media_Select = 159,
	Launch_App1 = 160,
	Launch_App2 = 161,
	Oem_Ax = 162,
	Ico_Help = 163,
	Ico_00 = 164,
	Processkey = 165, // IME Process key.
	Ico_Clear = 166,
	Attn = 167,
	Crsel = 168,
	Exsel = 169,
	Ereof = 170,
	Play = 171,
	Zoom = 172,
	Pa1 = 173,
	Oem_Clear = 174,
	Left_Meta = 175,
	Right_Meta = 176,
	First_Custom_Key,
	Last_Custom_Key = 250,
}

// Rml::Input::KeyModifier, one flag per bit.
Key_Modifier :: enum c.int {
	Ctrl        = 0,
	Shift       = 1,
	Alt         = 2,
	Meta        = 3, // The command key on macOS.
	Caps_Lock   = 4,
	Num_Lock    = 5,
	Scroll_Lock = 6,
}

// The key_modifier_state argument of the context_process_* procedures.
Key_Modifiers :: bit_set[Key_Modifier; c.int]

// Mouse button indices for context_process_mouse_button_down/up.
Mouse_Button :: enum c.int {
	Left   = 0,
	Right  = 1,
	Middle = 2,
}
