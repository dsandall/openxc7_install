`default_nettype none

module counter (
    input  wire        clk,
    output wire [15:0] led
);

    reg [39:0] r_count = 0;

    always @(posedge clk)
        r_count <= r_count + 1;

    // Bits [39:24] → visible counting on 16 LEDs
    // LD0 toggles at 100MHz / 2^25 ≈ 3Hz
    // Each higher LED is half the speed
    assign led = r_count[39:24];

endmodule
