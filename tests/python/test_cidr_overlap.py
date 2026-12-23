"""Tests for lib/python/cidr_overlap.py's overlap arithmetic and CLI."""

import json

import cidr_overlap


def write_lines(path, cidrs):
    path.write_text(
        "\n".join(json.dumps({"cidr": cidr, "name": cidr}) for cidr in cidrs) + "\n"
    )


def overlaps(tmp_path, left, right):
    left_file, right_file = tmp_path / "left.jsonl", tmp_path / "right.jsonl"
    write_lines(left_file, left)
    write_lines(right_file, right)
    lefts = cidr_overlap.load_records(str(left_file))
    rights = cidr_overlap.load_records(str(right_file))
    return [
        (o["left"]["cidr"], o["right"]["cidr"], o["relation"])
        for o in cidr_overlap.find_overlaps(lefts, rights)
    ]


def test_equal_ranges(tmp_path):
    assert overlaps(tmp_path, ["10.0.0.0/24"], ["10.0.0.0/24"]) == [
        ("10.0.0.0/24", "10.0.0.0/24", "equal")
    ]


def test_left_contains_right(tmp_path):
    assert overlaps(tmp_path, ["10.0.0.0/8"], ["10.20.0.0/16"]) == [
        ("10.0.0.0/8", "10.20.0.0/16", "contains")
    ]


def test_left_within_right(tmp_path):
    assert overlaps(tmp_path, ["10.20.0.0/16"], ["10.0.0.0/8"]) == [
        ("10.20.0.0/16", "10.0.0.0/8", "within")
    ]


def test_disjoint_ranges_do_not_overlap(tmp_path):
    assert overlaps(tmp_path, ["10.0.0.0/24"], ["10.0.1.0/24", "192.168.0.0/16"]) == []


def test_ipv6_overlap(tmp_path):
    assert overlaps(tmp_path, ["fd20:1:2::/64"], ["fd20:1:2::/48"]) == [
        ("fd20:1:2::/64", "fd20:1:2::/48", "within")
    ]


def test_ipv4_and_ipv6_are_never_compared(tmp_path):
    assert overlaps(tmp_path, ["0.0.0.0/0"], ["::/0"]) == []


def test_host_bits_are_ignored(tmp_path):
    assert overlaps(tmp_path, ["10.0.0.5/24"], ["10.0.0.0/25"]) == [
        ("10.0.0.5/24", "10.0.0.0/25", "contains")
    ]


def test_invalid_range_is_skipped_and_reported(tmp_path, capsys):
    assert overlaps(tmp_path, ["not-a-cidr", "10.0.0.0/24"], ["10.0.0.0/24"]) == [
        ("10.0.0.0/24", "10.0.0.0/24", "equal")
    ]
    assert "not-a-cidr" in capsys.readouterr().err


def test_main_prints_a_json_array(tmp_path, capsys):
    left_file, right_file = tmp_path / "l.jsonl", tmp_path / "r.jsonl"
    write_lines(left_file, ["10.0.0.0/24"])
    write_lines(right_file, ["10.0.0.0/25"])
    assert cidr_overlap.main(["x", str(left_file), str(right_file)]) == 0
    assert json.loads(capsys.readouterr().out)[0]["relation"] == "contains"


def test_main_reports_an_unreadable_file(tmp_path):
    assert (
        cidr_overlap.main(["x", str(tmp_path / "missing"), str(tmp_path / "missing")])
        == cidr_overlap.EXIT_UNREADABLE
    )
