import emden from "../..";
import grid from ".";
import os;

fn main() {
    let process_args = args();
    let arguments = process_args[1..];
    var output: u8[>..] = [];
    if arguments.len == 1 && arguments[0] == "--replay" {
        grid::replay(1, output);
        write_stdout(output);
        return;
    }
    var game = grid::start(1);
    if arguments.len == 0 {
        print("Grid skirmish. Enter l/r/u/d, strike, wait, or q.");
        grid::board(grid::view(game), output);
        write_stdout(output);
        var input: u8[>..] = [];
        while grid::view(game).outcome == grid::Outcome.Playing {
            input.clear();
            if !read_line(input) || input == "q" { break; }
            output.clear();
            play(game, input, output);
            write_stdout(output);
        }
    } else {
        for command in arguments { play(game, command, output); }
        write_stdout(output);
    }
}

fn play(game: grid::Game&, command: const u8[:], output: u8[>..]&) {
    var action = grid::Action.Wait;
    if command == "l" { action = grid::Action.Left; }
    else if command == "r" { action = grid::Action.Right; }
    else if command == "u" { action = grid::Action.Up; }
    else if command == "d" { action = grid::Action.Down; }
    else if command == "strike" { action = grid::Action.Strike; }
    else if command != "wait" { format(output, "Unknown command: ", command, "\n"); return; }
    let report = grid::step(game, action);
    format(output, report.result, "\n");
    grid::board(grid::view(game), output);
}
