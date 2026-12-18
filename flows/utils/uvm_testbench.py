# Copyright 2026 Thales DIS France SAS
#
# SPDX-License-Identifier: SHL-0.51
#
# Copyright and related rights are licensed under the Solderpad Hardware License, Version 0.51
# (the "License"); you may not use this file except in compliance with the License.
# You may obtain a copy of the License at http://solderpad.org/licenses/SHL-0.51.
# Unless required by applicable law or agreed to in writing, software, hardware and materials
# distributed under this License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR
# CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language
# governing permissions and limitations under the License.
#
# Contributors:
#   Yannick Casamatta, Thales - Original Author

"""
Compilation settings of the UVM testbench shared by the simulators.

The core-v-verif agents are generic: they cannot read the CVA6
configuration, so the widths of the core under test are given to them as
defines at compile time. This module computes those defines from the
RTL parameters; reading the parameters is left to the recipe
(`target_config.read_config_or_exit_rtl_param`).
"""


def core_v_verif_defines(xlen, nr_scoreboard_entries):
    """
    Defines giving the core-v-verif agents the widths of the core under
    test, as `NAME=value` strings.

    Args:
        xlen: `XLEN` parameter of the target
        nr_scoreboard_entries: `NrScoreboardEntries` parameter of the target

    The CV-X-IF agent takes its interface widths from UVMA_CVXIF_*. The
    values follow core/include/build_config_pkg.sv:
    X_RFR_WIDTH, X_RFW_WIDTH and X_HARTID_WIDTH are XLEN, X_ID_WIDTH is the
    width of a scoreboard index, X_NUM_RS is NrRgprPorts / NrIssuePorts = 2,
    and the issue and register interfaces are joint (X_ISSUE_REGISTER_SPLIT = 0).
    """
    id_width = max(1, (nr_scoreboard_entries - 1).bit_length())
    return [
        f"UVMA_CVXIF_X_RFR_WIDTH={xlen}",
        f"UVMA_CVXIF_X_RFW_WIDTH={xlen}",
        f"UVMA_CVXIF_X_HARTID_WIDTH={xlen}",
        f"UVMA_CVXIF_X_ID_WIDTH={id_width}",
        "UVMA_CVXIF_X_NUM_RS=2",
        "UVMA_CVXIF_X_ISSUE_REGISTER_SPLIT=0",
    ]
